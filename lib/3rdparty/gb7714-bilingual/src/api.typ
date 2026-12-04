// GB/T 7714 双语参考文献系统 - 公共 API

#import "@preview/citegeist:0.3.1": load-bibliography

#import "@preview/auto-pinyin:0.1.0": to-pinyin

#import "core/state.typ": (
  _bib-raw, _has-table,
  _bib-data, _cite-marker, _cn-first, _collect-citations,
  _compute-year-suffixes, _config, _pinyin-override, _style, _version,
)
#import "core/language.typ": detect-language
#import "core/utils.typ": format-citation-numbers
#import "versions/mod.typ": get-citation-config, get-version-config
#import "authors.typ": format-author-intext
#import "renderers/mod.typ": render-entry, resolve-entry-type

// `gb7714-bibliography` 的参数 `label` 会遮蔽内建 label() 函数，
// 在模块级保留一个不受遮蔽的引用供函数体内使用。
#let _make-label = label

/// 初始化 GB/T 7714 双语参考文献系统（内部实现）
///
/// - bib-content: BibTeX 文件内容
/// - hidden-bib: 隐藏的 bibliography 元素（用于让 @key 语法工作）
/// - style: 引用风格，"numeric"（顺序编码制）或 "author-date"（著者-出版年制）
/// - version: 标准版本，"2015" 或 "2025"（默认）
/// - show-url: 是否显示 URL（默认 true）
/// - show-doi: 是否显示 DOI（默认 true）
/// - show-accessed: 是否显示访问日期（默认 true）
/// - cn-first: 仅 `style: "author-date"`。`true`（默认）中文条目排在外文之前，`false` 外文在前
/// - pinyin-override: 仅 `author-date` 且中文条目。传给 `to-pinyin(..., style: "tone-num-end", override: ...)`；
///   override 中的音节须与 `tone-num-end` 形式一致（如 `cho2ng`），见 auto-pinyin 文档
/// - range-tilde: 顺序编码制下连续编号区间改用 "~" 连接（默认 false，即用 "-"）
/// - punct-width: 著录标点宽度：`auto`（默认，跟随版本配置）/ `"half"`（全部半角）/ `"full"`（全部全角）；
///   亦可传字典按类覆盖：键为 `default`（基准宽度，缺省 `auto`）及类别
///   `period` / `comma` / `colon` / `paren`（圆括号，同时控制左右）/ `semicolon`，
///   值为 `"half"` 或 `"full"`，如 `(default: "half", paren: "full")`
/// - bib-title: 为文档内所有文献表注册默认标题（`none` 表示一律不显示），
///   默认 `auto` 即不设置；`gb7714-bibliography(title:)` 显式传参优先于此。
/// - bib-full-control: 为文档内所有文献表注册默认渲染回调，签名 `(entries) => content`，
///   默认 `auto` 即不设置；`gb7714-bibliography(full-control:)` 显式传参优先于此。
#let init-gb7714-impl(
  bib-content,
  style: "numeric",
  version: "2025",
  show-url: true,
  show-doi: true,
  show-accessed: true,
  cn-first: true,
  pinyin-override: (:),
  range-tilde: false,
  punct-width: auto,
  bib-title: auto,
  bib-full-control: auto,
  doc,
) = {
  // 加载 bib 数据
  // sentence-case-titles: false 避免 citegeist 将英文标题转为 sentence case
  // （否则如 "Neural Networks for Text Classification" 会变为 "Neural networks for text classification"）
  let bib-data = load-bibliography(bib-content, sentence-case-titles: false)

  // 设置状态
  _bib-data.update(bib-data)
  _bib-raw.update(bib-content)
  _style.update(style)
  _version.update(version)
  _config.update((
    show-url: show-url,
    show-doi: show-doi,
    show-accessed: show-accessed,
    range-tilde: range-tilde,
    punct-width: punct-width,
    bib-title: bib-title,
    bib-full-control: bib-full-control,
  ))
  _cn-first.update(cn-first)
  _pinyin-override.update(pinyin-override)

  // 拦截 cite 元素
  show cite: it => {
    let key = str(it.key)

    // 放置 metadata 标记（用于后续 query 收集）
    _cite-marker(key)

    // 渲染引用
    context {
      let current-style = _style.get()
      let current-version = _version.get()
      let bib = _bib-data.get()
      let citations = _collect-citations()
      let cite-config = get-citation-config(current-version)

      // 获取 form 参数（nil, "normal", "prose", "full", "author", "year"）
      let form = it.form

      if current-style == "numeric" {
        // 顺序编码制
        let order = citations.at(key, default: citations.len() + 1)

        // 处理 supplement（页码等）
        let supplement-content = if it.supplement != none {
          [, #it.supplement]
        } else {
          []
        }

        // 根据 form 决定输出形式
        if form == "author" or form == "year" {
          // numeric 模式下 author/year 需要从 entry 获取
          let entry = bib.at(key, default: none)
          if entry != none {
            let lang = detect-language(entry)
            if form == "author" {
              let author-text = format-author-intext(
                entry.parsed_names,
                lang,
                version: current-version,
              )
              link(label("gb7714-ref-" + key), author-text)
            } else {
              // form == "year"
              let year = entry.fields.at("year", default: "n.d.")
              link(label("gb7714-ref-" + key), str(year))
            }
          } else {
            text(fill: red, "[??" + key + "??]")
          }
        } else if form == "prose" or form == "full" {
          // 非上标形式（散文引用）
          link(label("gb7714-ref-" + key), [[#order#supplement-content]])
        } else {
          // 默认/normal: 上标形式
          link(label("gb7714-ref-" + key), super[[#order#supplement-content]])
        }
      } else {
        // 著者-出版年制: （Author，Year）或（Author 等，Year）
        let entry = bib.at(key, default: none)
        if entry != none {
          // 检测语言
          let lang = detect-language(entry)
          let author-text = format-author-intext(
            entry.parsed_names,
            lang,
            version: current-version,
          )
          let year = entry.fields.at("year", default: "n.d.")

          // 计算年份后缀（消歧）
          let suffixes = _compute-year-suffixes(bib, citations)
          let suffix = suffixes.at(key, default: "")
          let year-with-suffix = str(year) + suffix

          // 处理 supplement（页码等）
          let supplement-content = if it.supplement != none {
            [#cite-config.author-year-sep#it.supplement]
          } else {
            []
          }

          // 括号和分隔符
          let lparen = cite-config.lparen
          let rparen = cite-config.rparen
          let sep = cite-config.author-year-sep

          // 根据 form 决定输出形式
          if form == "author" {
            // 仅作者
            link(label("gb7714-ref-" + key), author-text)
          } else if form == "year" {
            // 仅年份（带括号）
            link(label("gb7714-ref-" + key), [#lparen#year-with-suffix#rparen])
          } else if form == "prose" {
            // 散文形式: Author (Year) 或 Author（Year）
            link(
              label("gb7714-ref-" + key),
              [#author-text #lparen#year-with-suffix#supplement-content#rparen],
            )
          } else {
            // 默认/normal/full: (Author, Year)
            link(
              label("gb7714-ref-" + key),
              [#lparen#author-text#sep#year-with-suffix#supplement-content#rparen],
            )
          }
        } else {
          text(fill: red, "[??" + key + "??]")
        }
      }
    }
  }

  doc

  // 仅当文档内没有任何文献表时，才在末尾注册 @key 所需的原生表。
  // 放在末尾是因为任何前置内容都会让 pagebreak(weak: true, to: "odd") 生效（#13）；
  // 而无条件追加又会在用户结尾 set page(...) 之后多出一页（#22），故改为条件回落。
  context {
    if not _has-table.get() {
      hide(place(bibliography(bytes(_bib-raw.get()), title: none)))
    }
  }
}

// ============================================================================
// 低层 API：获取原始数据，用于完全自定义渲染
// ============================================================================

/// 获取被引用的条目列表（低层 API）
///
/// 返回一个数组，每个元素包含：
/// - `key`: 引用键
/// - `order`: 引用顺序（用于 numeric 模式编号）
/// - `year-suffix`: 年份消歧后缀（如 "a", "b"）
/// - `lang`: 检测到的语言（"zh" 或 "en"）
/// - `entry-type`: 解析后的条目类型（如 @book + entrysubtype=standard 解析为 "standard"），
///   用于区分已内部规范化的类型；需要原始 BibTeX 类型时使用 `raw-entry-type`
/// - `raw-entry-type`: 原始 BibTeX 条目类型
/// - `fields`: 原始字段字典（title, author, journal, year, ...）
/// - `parsed-names`: 解析后的作者/编者名字
/// - `rendered`: 使用默认渲染器生成的文本
/// - `ref-label`: 用于链接跳转的 label 对象
/// - `labeled-rendered`: 已附加 label 的渲染结果（推荐使用）
///
/// 使用方法：
/// ```typst
/// context {
///   let entries = get-cited-entries()
///   for e in entries {
///     // 方式1：使用已附加 label 的渲染结果
///     e.labeled-rendered
///     // 方式2：自定义内容 + label
///     [自定义内容 #e.ref-label]
///   }
/// }
/// ```
/// config 参数可选，默认显示所有

// 排序辅助函数（被 get-cited-entries 和 get-all-entries 共用）
#let _get-sort-key-for-name(name) = {
  let prefix = name.at("prefix", default: "")
  let family = name.at("family", default: "")
  if prefix != "" {
    prefix + " " + family
  } else {
    family
  }
}

// 著者-出版年制：单作者姓氏（含西文 prefix）的排序用字符串
#let _family-sort-key-author-date(name, lang, pinyin-override) = {
  let raw = _get-sort-key-for-name(name)
  if lang == "zh" {
    to-pinyin(raw, style: "tone-num-end", override: pinyin-override).join("")
  } else {
    lower(raw)
  }
}

#let _anonymous-sort-key-author-date(lang, pinyin-override) = {
  if lang == "zh" {
    to-pinyin("佚名", style: "tone-num-end", override: pinyin-override).join("")
  } else {
    "anonymous"
  }
}

#let _lang-bucket-for-sort(lang, cn-first) = {
  let is-zh = lang == "zh"
  if cn-first {
    if is-zh { 0 } else { 1 }
  } else {
    if is-zh { 1 } else { 0 }
  }
}

#let _sort-entries(entries, style) = {
  if style == "numeric" {
    entries.sorted(key: it => it.order)
  } else {
    let cn-first = _cn-first.get()
    let pinyin-override = _pinyin-override.get()
    // author-date: 可选中外文分组；中文作者按姓的拼音排序，外文仍按拉丁字母序
    entries.sorted(key: it => {
      // 获取排序用的名字（优先 author，其次 editor）
      let names = it.parsed-names.at("author", default: ())
      if names.len() == 0 {
        names = it.parsed-names.at("editor", default: ())
      }

      let lang-bucket = _lang-bucket-for-sort(it.lang, cn-first)
      let name-sort-keys = (lang-bucket,)
      if names.len() > 0 {
        for name in names {
          name-sort-keys.push(_family-sort-key-author-date(
            name,
            it.lang,
            pinyin-override,
          ))
        }
      } else {
        name-sort-keys.push(_anonymous-sort-key-author-date(
          it.lang,
          pinyin-override,
        ))
      }

      let year-sort-key = it.fields.at("year", default: "")
      name-sort-keys.push(year-sort-key)
      name-sort-keys
    })
  }
}

/// 构造单条文献记录（主表与独立表共用），字段含义见 `get-cited-entries()`。
/// - suffixes: 年份后缀消歧表；顺序编码制下不需要消歧，传空即可
/// - label-prefix: `ref-label` 的命名空间前缀，主表为 "gb7714-ref-"
/// - is-cited: 仅 `full` 列表需要标记；为 none 时不附加该字段
#let _build-entry-record(
  bib,
  key,
  order,
  style: "numeric",
  version: "2025",
  config: (show-url: true, show-doi: true, show-accessed: true),
  suffixes: (:),
  label-prefix: "gb7714-ref-",
  is-cited: none,
) = {
  let entry = bib.at(key, default: none)
  if entry == none { return none }

  let lang = detect-language(entry)
  // 顺序编码制不需要年份后缀消歧（用编号区分）
  let year-suffix = if style == "numeric" {
    ""
  } else {
    suffixes.at(key, default: "")
  }
  let rendered = render-entry(
    entry,
    lang,
    year-suffix: year-suffix,
    style: style,
    version: version,
    config: config,
  )
  let ref-label = label(label-prefix + key)
  let record = (
    key: key,
    order: order,
    year-suffix: year-suffix,
    lang: lang,
    entry-type: resolve-entry-type(entry),
    raw-entry-type: entry.at("entry_type", default: "misc"),
    fields: entry.at("fields", default: (:)),
    parsed-names: entry.at("parsed_names", default: (:)),
    rendered: rendered,
    // 便捷字段：用于链接跳转
    ref-label: ref-label, // label 对象，用法：[内容 #e.ref-label]
    labeled-rendered: [#rendered #ref-label], // 已附加 label 的渲染结果
  )
  if is-cited != none { record.insert("is-cited", is-cited) }
  record
}

/// 渲染文献表列表（主表与独立表共用）：标题处理 + 三种排版分支。
/// - title: `auto` 按正文语言取“参考文献 / References”；`none` 不显示；其余按内容渲染
/// - full-control: 传入则完全交给用户渲染
#let _render-entry-list(
  entries,
  title: auto,
  style: "numeric",
  full-control: none,
) = {
  let actual-title = title
  if title == auto {
    let is-chinese = text.lang == "zh"
    actual-title = heading(numbering: none, if is-chinese {
      "参考文献"
    } else { "References" })
  }
  if actual-title != none {
    actual-title
  }

  if full-control != none {
    full-control(entries)
  } else if style == "numeric" {
    // 顺序编码制：悬挂缩进
    set par(hanging-indent: 2em, first-line-indent: 0em)
    for e in entries {
      [[#e.order]#h(0.5em)#e.labeled-rendered]
      parbreak()
    }
  } else {
    // 著者-出版年制：悬挂缩进
    set par(hanging-indent: 2em, first-line-indent: 0em)
    for e in entries {
      e.labeled-rendered
      parbreak()
    }
  }
}

#let get-cited-entries(
  config: (show-url: true, show-doi: true, show-accessed: true),
) = {
  let bib = _bib-data.get()
  let citations = _collect-citations()
  let current-style = _style.get()
  let current-version = _version.get()
  let suffixes = _compute-year-suffixes(bib, citations)

  let entries = citations
    .pairs()
    .map(((key, order)) => _build-entry-record(
      bib,
      key,
      order,
      style: current-style,
      version: current-version,
      config: config,
      suffixes: suffixes,
    ))
    .filter(x => x != none)

  // 排序；著者-出版年制下列表顺序按姓排序，`order` 与列表顺序一致
  let sorted = _sort-entries(entries, current-style)
  if current-style == "author-date" {
    sorted = sorted
      .enumerate()
      .map(((i, e)) => {
        e.order = i + 1
        e
      })
  }
  sorted
}

/// 获取所有参考文献条目（即使未被引用）
///
/// 当 `full: true` 时使用此函数代替 `get-cited-entries()`
///
/// config 参数可选，默认显示所有
#let get-all-entries(
  config: (show-url: true, show-doi: true, show-accessed: true),
) = {
  let bib = _bib-data.get()
  let citations = _collect-citations()
  let current-style = _style.get()
  let current-version = _version.get()
  let suffixes = _compute-year-suffixes(bib, citations)

  // 按引用顺序为所有被引用的条目分配顺序号
  let cited-keys = citations.keys()
  let cited-count = cited-keys.len()

  // 处理被引用的条目（按引用顺序）
  let cited-entries = cited-keys
    .enumerate()
    .map(((i, key)) => _build-entry-record(
      bib,
      key,
      i + 1,
      style: current-style,
      version: current-version,
      config: config,
      suffixes: suffixes,
      is-cited: true,
    ))
    .filter(x => x != none)

  // 处理未被引用的条目
  let bib-keys = bib.keys()
  let uncited-keys = bib-keys.filter(k => (
    citations.at(k, default: none) == none
  ))

  let uncited-entries = uncited-keys
    .enumerate()
    .map(((i, key)) => _build-entry-record(
      bib,
      key,
      cited-count + i + 1,
      style: current-style,
      version: current-version,
      config: config,
      suffixes: suffixes,
      is-cited: false,
    ))
    .filter(x => x != none)

  // 合并并排序
  let all-entries = cited-entries + uncited-entries
  all-entries = _sort-entries(all-entries, current-style)

  // 重新分配 order（author-date 模式下按排序后的顺序）
  if current-style == "author-date" {
    all-entries = all-entries
      .enumerate()
      .map(((i, e)) => {
        e.order = i + 1
        e
      })
  }

  all-entries
}

// ============================================================================
// 高层 API：开箱即用，符合 GB/T 7714 标准
// ============================================================================

/// 渲染参考文献列表（高层 API）
///
/// - bib-content: 要渲染的 BibTeX 内容。缺省时使用 `init-gb7714` 注册的文献库
///   （即正文 `@key` 所依据的那份），并按引用情况编号；传入时渲染该文献库的全部
///   条目、从 `[1]` 重新编号，且不影响前者 —— 用于成果页等第二张文献表。
/// - manual-items: 手动条目列表：content 数组（元素为一条成果的完整著录文本，
///   也接受字符串），传入单个 content 时自动视为单条。条目不经 BibTeX 解析、
///   原样渲染，按数组顺序从 `[1]` 连续编号 —— 用于专利、获奖、项目等不便写入
///   .bib 的成果；编号、label 命名空间与 `full-control` 分发均与独立表一致，
///   且固定顺序编号（内置排版下不受 author-date 制影响）。
///   与 `bib-content` 互斥，同时传入将报错。
/// - title: 参考文献标题
///   - `auto`（默认）：根据正文语言自动选择（"参考文献" 或 "References"），一级标题
///   - `none`：不显示标题
///   - 自定义内容：直接显示（可传入 `heading(level: 2)[...]` 控制级别）
/// - full: 是否显示所有参考文献（即使未被引用），默认 false；
///   传入 `bib-content` 或 `manual-items` 时该表本就全量渲染，此参数被忽略
/// - title 与 full-control 的取值优先级：本次调用显式传参 > `init-gb7714` 注册的
///   `bib-title` / `bib-full-control` > 内置行为（`title: auto` 按语言生成标题、
///   `full-control` 用内置排版）。
/// - label: 独立表的 label 命名空间（默认 `gb7714-sec`），避免与主表
///   `gb7714-ref-*` 及其它独立表冲突；仅在使用 `bib-content` 或
///   `manual-items` 时生效
/// - full-control: 完全控制渲染的回调函数，签名 `(entries) => content`
///
/// 使用方法：
/// ```typst
/// #gb7714-bibliography()                                    // 主表
/// #gb7714-bibliography(full: true)                          // 主表，含未引用条目
/// #gb7714-bibliography(title: heading(level: 2)[参考文献])   // 自定义标题
/// #gb7714-bibliography(bib-content: read("pubs.bib"),       // 独立第二张表
///                      label: "pubs", title: none)
/// #gb7714-bibliography(manual-items: (                      // 手动条目表
///   [航小天. 示例学术论文[J]. 示例期刊, 2026, 1(1): 1-10.],
///   [航小天. 一种示例装置: 中国, CN202610000000.0[P]. 2026-01-01.],
/// ), label: "achievements", title: none)
/// #gb7714-bibliography(full-control: entries => {
///   for e in entries [
///     [#e.order]#h(0.5em)#e.rendered
///     #parbreak()
///   ]
/// })
/// ```
#let gb7714-bibliography(
  bib-content: none,
  manual-items: none,
  title: auto,
  full: false,
  label: none,
  full-control: auto,
) = {
  context {
    // 在第一张表的位置注册 @key 所需的原生表：此处已有用户内容，不会额外开页，
    // 也不在文档开头产生内容（避免 #13）。多张表只注册一次，防止 label 重复。
    let first-table = not _has-table.get()
    _has-table.update(true)
    if first-table {
      hide(place(bibliography(bytes(_bib-raw.get()), title: none)))
    }
    let current-style = _style.get()
    let current-config = _config.get()
    // 未显式传参时，回落到 init-gb7714 注册的默认值；仍未设置则用内置行为。
    let resolved-title = if title == auto {
      current-config.at("bib-title", default: auto)
    } else {
      title
    }
    let resolved-control = if full-control == auto {
      let registered = current-config.at("bib-full-control", default: auto)
      if registered == auto { none } else { registered }
    } else {
      full-control
    }

    // 手动条目：单个 content/字符串自动包成单条数组
    let items = if manual-items == none {
      none
    } else if type(manual-items) in (content, str) {
      (manual-items,)
    } else {
      manual-items
    }
    if items != none and bib-content != none {
      panic("gb7714-bibliography: `manual-items` 与 `bib-content` 互斥，不能同时传入")
    }

    if items != none {
      // 手动条目表：条目原样渲染、按数组顺序从 [1] 编号。记录形状与
      // _build-entry-record 同构，full-control 回调无法区分数据来源，
      // 故自定义渲染器对三种表一视同仁。
      let ns = if label != none { str(label) } else { "gb7714-sec" }
      let entries = items.enumerate().map(((i, item)) => {
        let ref-label = _make-label(ns + "-manual-" + str(i + 1))
        (
          key: "manual-" + str(i + 1),
          order: i + 1,
          year-suffix: "",
          lang: "zh",
          entry-type: "manual",
          raw-entry-type: "manual",
          fields: (:),
          parsed-names: (:),
          rendered: item,
          ref-label: ref-label,
          labeled-rendered: [#item #ref-label],
        )
      })
      // 手动表固定顺序编号：内置排版下不受 author-date 制影响（该分支不输出编号）
      _render-entry-list(
        entries,
        title: resolved-title,
        style: "numeric",
        full-control: resolved-control,
      )
    } else if bib-content == none {
      // 主表：数据来自 init-gb7714 注册的文献库
      let entries = if full {
        get-all-entries(config: current-config)
      } else {
        get-cited-entries(config: current-config)
      }
      _render-entry-list(
        entries,
        title: resolved-title,
        style: current-style,
        full-control: resolved-control,
      )
    } else {
      // 独立表：自带文献库，按 .bib 文件顺序全量编号，label 用独立命名空间。
      // dict 的迭代顺序不保证等于文件顺序（citegeist 0.2.2 下是哈希序），
      // 故按其 0.3.1 提供的 position 显式排序。
      let ns = if label != none { str(label) } else { "gb7714-sec" }
      let sec-bib = load-bibliography(bib-content, sentence-case-titles: false)
      let ordered = sec-bib.keys().sorted(
        key: k => sec-bib.at(k).at("position", default: 0))
      let entries = ordered
        .enumerate()
        .map(((i, key)) => _build-entry-record(
          sec-bib,
          key,
          i + 1,
          style: current-style,
          version: _version.get(),
          config: current-config,
          label-prefix: ns + "-",
        ))
        .filter(x => x != none)
      _render-entry-list(
        entries,
        title: resolved-title,
        style: current-style,
        full-control: resolved-control,
      )
    }
  }
}

/// 多引用合并：按作者分组，同作者年份用逗号，不同作者用分号
///
/// 用法：
/// ```typst
/// // 简单形式（字符串）
/// #multicite("smith2020a", "smith2020b", "jones2019")
///
/// // 混合形式（字符串 + 字典）
/// #multicite(
///   (key: "smith2020a", supplement: [260]),
///   "smith2020b",
///   (key: "jones2019", supplement: [Ch. 3]),
/// )
///
/// // 非上标形式
/// #multicite("smith2020a", "smith2020b", form: "prose")
///
/// // 内容体形式（支持 @key 引用和页码）
/// #multicite[@smith2020 @jones2021]
/// #multicite[@smith2020[p. 42] @jones2021]
/// ```
///
/// 参数：
/// - keys: 引用键列表，每个元素可以是：
///   - 字符串：引用键
///   - 字典：(key: 引用键, supplement: 页码)
///   - 内容体中的 @key 引用
/// - form: 引用形式（可选）
///   - none/"normal": 默认（numeric 上标，author-date 带括号）
///   - "prose": 非上标形式
///
/// 输出：
/// - numeric 模式：[1, 260; 2-3]（带 supplement 的单独显示，其他压缩）
/// - author-date 模式：（Smith，2020a, 260，2020b；Jones，2019, Ch. 3）
#let multicite(..args) = {
  let raw-list = args.pos()
  let form = args.named().at("form", default: none)

  // 边界情况：空引用列表
  if raw-list.len() == 0 {
    return []
  }

  // 内容体形式：#multicite[@key1 @key2 ...]
  // 当传入内容体时，会作为一个 content 类型的 positional 参数到达
  let normalized = if (
    raw-list.len() == 1 and type(raw-list.first()) == content
  ) {
    let body = raw-list.first()
    let children = if body.has("children") {
      body.children
    } else {
      (body,)
    }
    children
      .filter(it => it != [ ] and it != parbreak())
      .map(it => {
        if it.func() == ref {
          // @key 或 @key[supplement]
          let key = str(it.target)
          let supp = it.at("supplement", default: none)
          // ref supplement 为 auto 时表示没有指定 supplement
          let supp = if supp == auto { none } else { supp }
          (key: key, supplement: supp)
        } else {
          // 忽略其他内容（如普通文字）
          none
        }
      })
      .filter(it => it != none)
  } else {
    // 传统形式：字符串或字典参数
    raw-list.map(item => {
      if type(item) == str {
        (key: item, supplement: none)
      } else {
        (
          key: item.at("key"),
          supplement: item.at("supplement", default: none),
        )
      }
    })
  }

  // 放置所有 metadata 标记（用于收集引用顺序）
  for item in normalized {
    _cite-marker(item.key)
  }

  context {
    let bib = _bib-data.get()
    let citations = _collect-citations()
    let suffixes = _compute-year-suffixes(bib, citations)
    let current-style = _style.get()
    let current-version = _version.get()
    let cite-config = get-citation-config(current-version)

    if current-style == "numeric" {
      // 顺序编码制：保持原始顺序，连续的无 supplement 引用压缩
      // 格式：[1：250, 2-4]（整体在一个方括号内，用逗号分隔）
      let parts = ()
      let pending-orders = () // 待压缩的编号
      let range-sep = if _config.get().at("range-tilde", default: false) { "~" } else { "-" }

      for item in normalized {
        let order = citations.at(item.key, default: 0)
        if item.supplement != none {
          // 有 supplement：先输出之前积累的无 supplement 编号，再输出当前
          if pending-orders.len() > 0 {
            let formatted = format-citation-numbers(pending-orders, sep: range-sep)
            parts.push(formatted)
            pending-orders = ()
          }
          // 编号：页码
          parts.push([#order#cite-config.locator-sep#item.supplement])
        } else {
          // 无 supplement：累积待压缩
          pending-orders.push(order)
        }
      }

      // 处理剩余的无 supplement 编号
      if pending-orders.len() > 0 {
        let formatted = format-citation-numbers(pending-orders, sep: range-sep)
        parts.push(formatted)
      }

      let first-key = normalized.first().key
      let result = parts.join(", ")
      let linked = link(label("gb7714-ref-" + first-key), [[#result]])

      // 根据 form 决定是否上标
      if form == "prose" or form == "full" {
        linked
      } else {
        super(linked)
      }
    } else {
      // 著者-出版年制：按作者分组
      // 收集引用信息
      let cite-info = normalized
        .map(item => {
          let entry = bib.at(item.key, default: none)
          if entry == none {
            return none
          }
          let names = entry.parsed_names.at("author", default: ())
          let first-author = if names.len() > 0 {
            names.first().at("family", default: "")
          } else {
            "?"
          }
          let lang = detect-language(entry)
          let year = str(entry.fields.at("year", default: "n.d."))
          let suffix = suffixes.at(item.key, default: "")
          (
            key: item.key,
            author: first-author,
            author-count: names.len(),
            year: year + suffix,
            lang: lang,
            supplement: item.supplement,
          )
        })
        .filter(x => x != none)

      // 按作者分组
      let groups = (:)
      for info in cite-info {
        if info.author not in groups {
          groups.insert(
            info.author,
            (
              author: info.author,
              author-count: info.author-count,
              lang: info.lang,
              years: (),
              first-key: info.key,
            ),
          )
        }
        // 年份带 supplement
        let year-entry = if info.supplement != none {
          (year: info.year, supplement: info.supplement)
        } else {
          (year: info.year, supplement: none)
        }
        groups.at(info.author).years.push(year-entry)
      }

      // 括号
      let lparen = cite-config.lparen
      let rparen = cite-config.rparen

      // 渲染每个作者组
      let parts = ()
      for (author, group) in groups.pairs() {
        // 格式化作者名
        let author-text = if group.author-count >= 2 {
          author + " " + (if group.lang == "zh" { "等" } else { "et al." })
        } else {
          author
        }
        // 连接年份（带 supplement）
        let years-parts = group.years.map(ye => {
          if ye.supplement != none {
            [#ye.year#cite-config.locator-sep#ye.supplement]
          } else {
            ye.year
          }
        })
        let years-content = years-parts.join(cite-config.author-year-sep)

        // 根据 form 决定格式
        if form == "prose" {
          // prose: Author (2020a, 2020b)
          parts.push([#author-text #lparen#years-content#rparen])
        } else {
          // normal: Author, 2020a, 2020b（整体加括号）
          parts.push([#author-text#cite-config.author-year-sep#years-content])
        }
      }

      // 用分号连接不同作者
      let result = parts.join(cite-config.multi-sep)
      let first-key = normalized.first().key

      if form == "prose" {
        // prose: 各组已经带括号，直接连接
        link(label("gb7714-ref-" + first-key), result)
      } else {
        // normal: 整体加括号
        link(label("gb7714-ref-" + first-key), [#lparen#result#rparen])
      }
    }
  }
}
