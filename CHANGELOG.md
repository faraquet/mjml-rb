# Changelog

## 0.7.0 — 2026-12-12

- Make loading project settings and Ruby component files separate opt-ins.
  Enable `load_mjml_packages: true` for trusted projects that list Ruby files.
- Preserve component styles when inlining CSS and handle quoted font names,
  table links, inline spacing and CSS fallback declarations correctly.
- Validate CSS units and colors more closely against MJML 5.4.1.
- Recognize partials with leading comments, track include symlinks in watch
  mode and retry blocked outputs after the next edit.
- Speed up formatting of large messages and accept nested CSS blocks when
  checking template delimiters.
- Scope source metadata to MJML nodes and exercise Rails integration in CI.

See the [release notes and upgrade guidance](docs/releases/v0.7.0.md).

## 0.6.3 — 2026-12-12

- Ship only the Ruby runtime files, the `mjml` CLI and both license files.
- Link to the versioned usage guide and changelog from RubyGems.

See the [release notes](docs/releases/v0.6.3.md).

## 0.6.2 — 2026-12-12

- Reject CLI output paths that would overwrite an input or share a destination.
- Keep the last successful HTML file after a failed build, including in
  `--watch` mode. Replace successful file outputs atomically.
- Process `--read` and positional inputs together and report unmatched files
  and globs before compiling, validating or watching.
- Preserve escaped text alongside HTML elements in `mj-table` cells.
- Combine CSS classes from multiple `mj-class` definitions in the listed order.
- Preserve repeated `mj-style` blocks in the document head and during CSS inlining.

See the [release notes and upgrade guidance](docs/releases/v0.6.2.md).

## 0.6.1 — 2026-11-05

- Raise the minimum `nokogiri` version from 1.13 to 1.19.5, which fixes
  use-after-free, mutation XSS, and JRuby SSRF vulnerabilities.
- Keep the MJML compatibility target at 5.4.1.

See the [release notes](docs/releases/v0.6.1.md) and
[Nokogiri security release](https://github.com/sparklemotion/nokogiri/releases/tag/v1.19.5).

## 0.6.0 — 2026-10-16

Target MJML 5.4.1 with a development-only pinned reference compiler. Runtime
compilation remains pure Ruby and synchronous.

Requires Ruby >= 3.3, `css_parser` >= 1.17 and < 4, and Nokogiri >= 1.13.

- Support `css_parser` 3.x alongside 1.x and 2.x, with all three dependency
  lines in the Ruby 3.3, 3.4 and 4.0 CI matrix.
- Disable includes by default; add canonical root allowlists and structured
  include diagnostics. Track recursive dependencies in watch mode.
- Move body id/class and preview ownership to `mj-body`; add responsive section
  gutters, social icon borders, string radii and v5 hero/accordion behavior.
  Body-targeted CSS can change the background below short emails in browser
  previews; update selectors that previously targeted the inner article.
- Preserve Outlook conditionals and raw/template whitespace during formatting;
  add CSS template validation and configurable CSS compaction.
- Accept upstream option aliases, opt-in `.mjmlconfig` options, and explicit
  unsupported-option errors. Make CLI validation silent and render-free.
- Fix default column widths, raw siblings, social ending content, image width,
  CSS include order and shared component registration metadata.
- Include release and usage documentation in the gem so relative README links
  work after installation.

See [the release notes](docs/releases/v0.6.0.md),
[the migration guide](docs/MIGRATING_TO_V5.md) for breaking changes and
[the compatibility audit](docs/PARITY_AUDIT.md) for remaining differences.
