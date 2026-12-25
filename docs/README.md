# Brief4you Documentation

One topic, one canonical home. Edit docs **in place** — never append dated changelog sections (Git tracks history).

| File | Owns | Read / Update When |
|---|---|---|
| [`product.md`](./product.md) | Vision, users, scope, functional & non-functional requirements | Deciding **what** the product does or **why** |
| [`architecture.md`](./architecture.md) | System diagram, workflows, Web/Chrome/iOS source map, API map, deployment | Changing services, routes, auth, or deployments |
| [`database.md`](./database.md) | Tables, ownership rules, ER diagram, cascade/delete behavior | Changing SQLAlchemy models or storage keys |
| [`design.md`](./design.md) | Brand identity (*The Brief Ribbon*), navigation, copy rules, component specs, UI rules | Designing or building any UI screen |
| [`design-tokens.json`](./design-tokens.json) | Machine-readable colors, gradients, typography, spacing, radii, shadows, motion | Changing exact visual values (`styles.css`, `ext.css`, `Theme.swift`) |
| [`release-checklist.md`](./release-checklist.md) | Pending external/store launch tasks (Sign in with Apple, Render, Chrome Web Store) | Preparing a public store release (delete/archive after launch) |
| [`assets/`](./assets/) | Architecture & flow SVG diagrams | Updating system diagrams |

## Maintenance Rules
1. **Do not duplicate facts** — link to the owning document above.
2. **English only** and **`lowercase-kebab-case`** filenames across `docs/`.
3. **Source code is authoritative** if a doc drifts from the checked-out code in `Jackkk/links-app` or `Jackkk/MyTestApp`.
