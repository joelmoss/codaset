# UI component libraries for Codaset (no React, no heavy framework)

Maintenance status checked on **2026-11-14**, from the GitHub API and the npm registry. Local facts about Codaset come from the repo itself. Where I could not confirm something from a primary source, I say so. "Unverified" means exactly that.

## 0. Verdict (2026-11-14)

**Keep `elements.css`; adopt no library.** Basecoat, Oat and Web Awesome were each built on the card
page and compared side by side, including whether an open dropdown survives a live sync morph.
None earned its cost: Basecoat needs a class on every element and lost an open menu on every
morph; Oat came closest but its menu jumped on a morph; Web Awesome had too many caveats (shadow
DOM, CSP, size). The full verdict and the prototype live on the branch
`prototype/basecoat-card-page` (verdict commit `3d19d2c`). What came out of it: the
`data-sync-client-attrs` morph rule, and borrowing decisions (status-tone badges, button states)
into `DESIGN.md` rather than a library.

## 1. Summary and recommendation

Codaset already has what most of these libraries sell: classless element styles, `light-dark()` tokens, a 44px touch target and a native `<dialog>` (`DESIGN.md`, `lib/themes/elements.css`, 610 lines). So adopting a library mainly buys fewer decisions made by the team, plus widgets the app does not yet have. It does not buy a new architecture.

Top options:

1. **Oat** (`@knadh/oat`). The closest match to the app's existing approach. It styles semantic HTML without classes, uses `light-dark()`, `popover` and `:has()`, and has four small custom elements (`ot-dropdown`, `ot-tabs`, `ot-taginput`, `ot-upload`). About 10KB min+gz, MIT, v1.1.0 released 2026-11-01. Weaknesses: young, one maintainer, and I found no 44px touch-target rule in its button CSS. Recommended as a **spike first** (one page), not a wholesale swap.
2. **Basecoat** (`basecoat-css`). The shadcn/ui look as plain HTML, CSS and small vanilla JS. Standalone CDN-style CSS builds exist, so Tailwind is not required to consume it. More polished and a bigger component set than Oat. It needs one class per component (`btn`, `badge`, `card`), with variants as data attributes (`data-variant="outline"`), and dark mode is a `.dark` class, not the OS media query. v1.1.0, 2026-10-23, MIT.
3. **Web Awesome Core**, only for specific complex widgets the app cannot cheaply build natively. Best accessibility and breadth, MIT core, very active. But it is Lit and shadow DOM, dark mode is a `.wa-dark` class, and it is the riskiest fit with DOM morphing.

Not recommended:

- **Pico CSS**: archived and officially unmaintained (final release v2.1.1, March 2025).
- **Shoelace**: archived and "sunset"; Web Awesome is the successor.
- **daisyUI**: requires Tailwind, which the app does not use.
- **Material Web**: "in maintenance mode pending new maintainers"; a Material look the app does not want.
- **Fluent UI Web Components** and **Spectrum Web Components**: active but tied to Microsoft and Adobe design languages and shadow DOM; poor fit for a bespoke look.
- **Open Props UI**: pure CSS, but a copy-and-paste community kit with a thin primary-source trail (see section 3).

A reasonable alternative is to keep `elements.css` and borrow ideas selectively. Oat is MIT, small and readable.

## 2. Comparison table

| Candidate | Approach | JS required | Tailwind | Dark mode | Mobile / touch | Accessibility | Licence | Latest release | Fit with Phlex + morphing |
|---|---|---|---|---|---|---|---|---|---|
| Oat | Classless semantic CSS + 4 custom elements | Only tabs, dropdown, tag input, upload | No | `color-scheme: light dark` + `light-dark()`; no `data-theme` in its CSS | No 44px rule found in button CSS | Claims semantic HTML, ARIA roles, keyboard support | MIT | v1.1.0, 2026-11-01 | Good: light DOM, no shadow DOM |
| Basecoat | Class-based CSS (shadcn port) + small vanilla JS | Only 11 interactive components | Authored for it; CDN CSS builds standalone | `.dark` class | Not verified | Claims "accessibility selectors"; no ARIA conformance claim | MIT | 1.1.0, 2026-10-23 | Good: light DOM; has `init`/`refresh` API for re-init after DOM changes |
| Web Awesome | Web components (Lit, shadow DOM) + optional CSS themes | Yes (loader/components) | No | `.wa-dark` class (no `prefers-color-scheme` in its styles) | Not verified | Claims accessibility built in | MIT core; Pro is paid | 3.14.0, 2026-09-24 | Risky: shadow DOM, async upgrade |
| Shoelace | Web components | Yes | No | class based | n/a | n/a | MIT | 2.20.1, 2025-03-11 | Dead: archived |
| Pico CSS | Classless/class-light CSS | No | No | `prefers-color-scheme` + `data-theme` | Not verified | None claimed on docs page read | MIT | 2.1.1, 2025-03-15 | Excellent fit, but unmaintained |
| Open Props | Tokens only (CSS custom properties) | No | No | n/a (tokens) | n/a | n/a | MIT | 1.7.23, 2026-01-31 | Neutral |
| Open Props UI (`opui-css`) | Copy-paste CSS components | No | No | Not verified | Not verified | Not verified | npm says MIT; GitHub licence field empty | 5.4.3, 2026-09-18 | Likely fine (CSS) |
| daisyUI | Class-based Tailwind plugin | No | **Yes** | themes | Not verified | Not verified | MIT | v5.8.0, 2026-11-12 | Blocked by Tailwind |
| Material Web | Web components (Lit) | Yes | No | Material tokens | Not verified | Material a11y | Apache-2.0 | v2.5.0, 2026-07-15 | Maintenance mode; shadow DOM |
| Fluent UI Web Components | Web components (FAST) | Yes | No | `setTheme` with `webDarkTheme` | Not verified | Not verified | MIT (npm) | 3.2.1, 2026-11-10 | Shadow DOM; Microsoft look |
| Spectrum Web Components | Web components (Lit) | Yes | No | Not verified | Not verified | Not verified | Apache-2.0 | gen1-1.12.6, 2026-11-10 | Shadow DOM; Adobe look |
| Proscenium UI | Phlex/Rails components + custom elements | Yes (dropdown etc.) | No | per-component `light-dark()` | Not verified | Not verified | MIT | 0.2.1 (gem), last commit 2026-10-08 | Native to the stack |

## 3. Candidates in detail

### Oat
- Described as "Semantic, minimal, zero dependencies. ~10KB CSS and JS". Semantic tags "are styled contextually out of the box without classes". "A few dynamic components are WebComponents". [README](https://github.com/knadh/oat)
- Dark mode: "Automatically picks up dark theme based on system preferences" per [oat.ink](https://oat.ink). The 1.1.0 package sets `color-scheme: light dark` and uses `light-dark()` throughout. It has no `data-theme` switch of its own. That is the same mechanism as `tokens.css`, so forcing a theme means setting `color-scheme`, as Codaset already does. Checked in the [npm tarball](https://www.npmjs.com/package/@knadh/oat).
- The tarball's CSS uses `popover` (28 occurrences) and `:has()` (8). Its JS defines four custom elements: `ot-dropdown`, `ot-tabs`, `ot-taginput`, `ot-upload`. Sizes: `oat.min.css` 32KB raw, `oat.min.js` 11KB raw (oat.ink quotes 7KB CSS and 2.9KB JS gzipped).
- The FAQ says "Tabs, dropdowns and toasts need" JS. Theming is "overriding a handful of CSS variables". Accessibility claims are "Proper keyboard navigation support for all components and elements" and ARIA roles "forced in many places" ([oat.ink](https://oat.ink)). I did not test these.
- Touch: the tarball's `button.css` uses padding, with no 44px minimum I could find. Codaset's own rule would still be needed.
- MIT. Latest release v1.1.0 on 2026-11-01; last push 2026-11-01 ([GitHub API](https://api.github.com/repos/knadh/oat)). 5.6k stars. Risk: young project, single author.

### Basecoat
- "a Tailwind CSS, vanilla HTML/CSS/JavaScript implementation of the shadcn/ui design system", with no "React, Radix, or framework runtime dependencies" ([README](https://github.com/hunvreus/basecoat)). Mentions Jinja and Nunjucks templates; no Rails guidance.
- Tailwind: "Basecoat is authored for Tailwind CSS". The CDN stylesheets are standalone, but then Tailwind utility classes such as `bg-primary` are unavailable ([install docs](https://basecoatui.com/installation/)).
- JS: "Most components are CSS-only." JS is needed for Accordion, Combobox, Command, Drawer, Dropdown Menu, Popover, Select, Sidebar, Slider, Tabs, Toast (same page). The README documents `window.basecoat.init`, `initAll` and `refresh`, which suits re-initialising after a morph.
- Dark mode: in the 1.1.0 tarball the CDN CSS keys off a `.dark` class (`color-scheme: dark`), with no `prefers-color-scheme`. It would need a small script, or a mapping of `.dark` to Codaset's `data-theme`.
- Size: `basecoat-base.cdn.min.css` is about 12.8KB gzipped; `js/all.min.js` about 11KB gzipped (my measurement of the npm tarball). Each component needs one class (`class="btn"`), but variants are data attributes (`data-variant="outline"`, `data-size="sm"`), so `DESIGN.md`'s "variations are attributes, never utility classes" survives. What it costs is a class on every element, which the classless `elements.css` avoids.
- MIT. 1.1.0, 2026-10-23; last push the same day ([GitHub API](https://api.github.com/repos/hunvreus/basecoat)).

### Web Awesome (Shoelace successor)
- Built with Lit; MIT; "Works with all frameworks"; the README says you do not need a build ([GitHub](https://github.com/shoelace-style/webawesome)). npm 3.14.0 (2026-09-24), 17.5MB unpacked including all builds ([npm](https://www.npmjs.com/package/@awesome.me/webawesome)). 73 component folders in `dist/components`.
- Free vs Pro: Pro adds "charts, data grids, comboboxes, date pickers, and video", premium themes, and is a per-seat subscription; Core is MIT ([pricing](https://webawesome.com/pricing)). Note the combobox is Pro, so the free tier lacks one.
- The package includes `styles/native.css` (1,442 lines) which styles plain `a`, `button` and form elements with Web Awesome tokens and a focus ring (`:focus-visible`). A docs page summary described "Native Styles" as Pro; the file ships in the MIT npm package, so treat the docs wording as unresolved.
- Dark mode: the styles key off a `.wa-dark` class; I found no `prefers-color-scheme` in `dist/styles`. Following the OS needs a script. The docs page for colour schemes returned 404, so I could not read the official explanation.
- Docs say nothing about Rails, Turbo, SSR or morphing ([frameworks page](https://webawesome.com/docs/frameworks/)). The package depends on `@lit-labs/ssr`, but I did not test SSR.
- Morphing: components are custom elements with shadow DOM that upgrade after load. Idiomorph can patch attributes and light-DOM children, but internal state (open, value) lives in the component. This is my inference, not tested.
- Active: last push 2026-11-13 ([GitHub API](https://api.github.com/repos/shoelace-style/webawesome)).

### Shoelace
Dead. Notice: "Shoelace is sunset. There is no active development on this codebase." The repo is archived, last release 2.20.1 on 2025-03-11 ([README](https://raw.githubusercontent.com/shoelace-style/shoelace/next/README.md), [GitHub API](https://api.github.com/repos/shoelace-style/shoelace)).

### Pico CSS
"Pico CSS is no longer maintained"; v2.1.1 is the final release; the repo is archived. The maintainer says a rewrite would be "a different project" ([README](https://raw.githubusercontent.com/picocss/pico/main/README.md)). Dark mode would otherwise fit: automatic via `prefers-color-scheme`, manual via `data-theme` ([docs](https://picocss.com/docs/color-schemes)). It has Modal, Dropdown, Accordion and form controls ([docs](https://picocss.com/docs)). Dropped.

### Open Props and Open Props UI
- Open Props is design tokens only (MIT, 1.7.23, 2026-01-31) ([npm](https://www.npmjs.com/package/open-props), [repo](https://github.com/argyleink/open-props)). It could replace hand-picked spacing, radius and easing values in `tokens.css`, but it does not decide component behaviour.
- Open Props UI is a separate community project, not in the `argyleink` org: repo [felix-bohlin/ui](https://github.com/felix-bohlin/ui), npm [`opui-css`](https://www.npmjs.com/package/opui-css) 5.4.3 (2026-09-18), peer dependency on `open-props`. Adam Argyle announced it on [his site](https://nerdy.dev/open-props-ui). GitHub's licence field is empty while npm says MIT, so the licence is unclear. A search listing says it is copy-paste CSS and uses container queries and layers (secondary summary; I did not open its docs). I could not verify dark mode, touch targets or accessibility.

### daisyUI
Install docs: "You need Node.js and Tailwind CSS installed" ([docs](https://daisyui.com/docs/install/)). The README calls it "The most popular, free and open-source component library for Tailwind CSS". MIT, v5.8.0 (2026-11-12), very active. A Tailwind build alongside Proscenium/bun is extra tooling the app has avoided. Dropped.

### Material Web
README: "MWC is in maintenance mode pending new maintainers" ([GitHub](https://github.com/material-components/material-web)). Apache-2.0, v2.5.0 on 2026-07-15, Lit-based. Dropped.

### Fluent UI Web Components
`@fluentui/web-components` 3.2.1 (2026-11-10), MIT per npm. Styled with CSS-variable tokens, themes `webLightTheme` and `webDarkTheme` applied through `setTheme`; each component ships declarative-shadow-DOM templates; peer dependencies `@microsoft/fast-element` and `@microsoft/focusgroup-polyfill` ([README](https://raw.githubusercontent.com/microsoft/fluentui/master/packages/web-components/README.md), [package.json](https://raw.githubusercontent.com/microsoft/fluentui/master/packages/web-components/package.json)). The monorepo's GitHub licence field reads NOASSERTION. Microsoft look, JS-driven dark mode. Not pursued further.

### Spectrum Web Components
Adobe, Apache-2.0, Lit-based, `gen1-1.12.6` on 2026-11-10 ([README](https://github.com/adobe/spectrum-web-components), [npm](https://www.npmjs.com/package/@spectrum-web-components/button)). It is "mainly used by Adobe product teams". I could not read its theming or dark-mode docs. Adobe look; not pursued.

### Proscenium UI (already in the app)
- A Rails gem by the same author as Proscenium: `proscenium-ui` 0.2.1, MIT, git source in `Gemfile.lock`, last commit 2026-10-08 ([repo](https://github.com/joelmoss/proscenium-ui), local gem `proscenium-ui-64f6e691e4cc`). Its README is the unedited Rails stub, so there are no docs to cite.
- Contents (from the gemspec file list): Badge, Breadcrumbs, Combobox, Dropdown, DropdownMenu, Flash, Form fields (input, textarea, select, checkbox, radio, tel, rich textarea), UJS helpers (confirm, disable-with), and Heroicons SVGs. The `package.json` pulls `@floating-ui/dom` and `sourdough-toast`; React and Trix are optional peers, and some field files are `.jsx`.
- Codaset uses only the Dropdown: `SiteHeader::UserMenu`, `OrgDropdown` and `ProjectDropdown` subclass `Proscenium::UI::Dropdown` (`pui-dropdown`, using popover with Floating UI positioning).
- It is not a design system for buttons, focus rings, spacing or contrast. The Badge uses `light-dark()` and `--puiBadge--*` variables. It is a sensible place to keep adding Rails-aware widgets, but it will not remove the small design decisions by itself. Maturity is pre-1.0 and single-author.

## 4. What adoption would look like (Oat, as the top pick)

What would change:
- Import `oat.min.css` (or the per-component files in `css/`) into the layout, under a cascade layer below app CSS. `tokens.css` and `elements.css` already use `@layer base`.
- `elements.css` would shrink: buttons, forms, tables, alerts, badges, cards and tooltips would come from Oat. Map Oat's theme variables onto Codaset's tokens (`--bg-*`, `--line-*`, `--text-*`, `--accent`) so the orange accent and Inter stay. Colour literals stay confined to `tokens.css`.
- The 44px touch-target rule, the danger and quiet button variants, `a[data-variant-button]`, `form[data-as="link"]` and the `<dialog>` focus behaviour stay as Codaset extras. Oat has a `dialog.css` to compare against.

What stays:
- `tokens.css`, `DESIGN.md`, the Workroom style, sync components and the Proscenium UI dropdowns. Oat's `ot-dropdown` would not replace them without a reason.

Effort: a one-page spike is roughly a day. A full swap touches every view's visual output and needs a design-review pass (DESIGN.md says the app has a design-review process); I would guess one to two weeks, which is my estimate, not a measurement.

Risks:
- **Morphing**: Oat's custom elements are light DOM, so Idiomorph can morph their children. Their state (open dropdown, active tab) would still be lost or fought on morph. They would need `data-sync-preserve` or a re-sync hook, per `docs/realtime-sync-plan.md`. Popover state set via `showPopover()` lives on the element; test it.
- **Shadow DOM** (Web Awesome, Fluent, Spectrum, Material): internal styling is only reachable through documented parts and custom properties, so Codaset's `light-dark()` tokens would need mapping, and morph cannot see inside.
- **Dark mode**: Oat's mechanism matches Codaset's; Basecoat and Web Awesome need a class set from script.
- **Maintenance**: Oat is one maintainer and one month into v1. Mitigation: it is 114KB unpacked, MIT, and can be vendored.
- **Overlap**: the app's own elements.css already does most of this, so the gain may not justify a migration.

Suggested next step: spike Oat on the card page behind a flag; compare against Basecoat on the same page; decide from the screenshots.

## 5. Sources

Primary, all accessed 2026-11-14:
- npm registry JSON (versions, dates, licences, sizes): https://registry.npmjs.org/@knadh/oat, /basecoat-css, /daisyui, /@awesome.me/webawesome, /@shoelace-style/shoelace, /@picocss/pico, /open-props, /opui-css, /@material/web, /@fluentui/web-components, /@spectrum-web-components/button
- GitHub API (releases, pushed_at, archived, licence): https://api.github.com/repos/knadh/oat, /hunvreus/basecoat, /shoelace-style/webawesome, /shoelace-style/shoelace, /picocss/pico, /saadeghi/daisyui, /material-components/material-web, /microsoft/fluentui, /adobe/spectrum-web-components, /argyleink/open-props, /felix-bohlin/ui, /joelmoss/proscenium-ui
- Oat: https://github.com/knadh/oat, https://oat.ink
- Basecoat: https://github.com/hunvreus/basecoat, https://basecoatui.com/installation/
- Web Awesome: https://github.com/shoelace-style/webawesome, https://webawesome.com/docs/, https://webawesome.com/docs/frameworks/, https://webawesome.com/pricing
- Shoelace: https://raw.githubusercontent.com/shoelace-style/shoelace/next/README.md
- Pico: https://raw.githubusercontent.com/picocss/pico/main/README.md, https://picocss.com/docs, https://picocss.com/docs/color-schemes
- daisyUI: https://daisyui.com/docs/install/, https://github.com/saadeghi/daisyui
- Material Web: https://github.com/material-components/material-web
- Fluent: https://raw.githubusercontent.com/microsoft/fluentui/master/packages/web-components/README.md and package.json
- Spectrum: https://github.com/adobe/spectrum-web-components
- Open Props UI announcement (author's own site): https://nerdy.dev/open-props-ui
- Local: `Gemfile.lock`, `DESIGN.md`, `lib/themes/*.css`, `docs/realtime-sync-plan.md`, and the installed `proscenium-ui` gem source.

Measured by me from downloaded npm tarballs: Oat CSS features and file sizes, Basecoat gzipped sizes and `.dark` mechanism, Web Awesome `wa-dark` and `native.css`.

Secondary (labelled): a search-result summary of Open Props UI's feature list (cssscript.com listing), used only for the "copy-paste, container queries" description.

Could not verify: touch-target sizes and accessibility conformance for every library (only vendor claims, untested); Web Awesome's official dark-mode and SSR docs (404 or silent); Spectrum's theming and dark mode; Open Props UI licence and dark mode; behaviour of any library under Idiomorph (no library documents it; my morphing notes are inference).
