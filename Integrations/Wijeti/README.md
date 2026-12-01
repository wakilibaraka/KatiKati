# Wijeti integration

Six KatiKati desktop boxes ship as first-party **KatiKati Originals** in
[Wijeti](https://github.com/wakilibaraka/Wijeti). They run in Wijeti's native
widget host, so KatiKati does not need to be running for them to appear.

- **Catalog entry point:** <https://raw.githubusercontent.com/wakilibaraka/Wijeti/main/catalog/index.json>
- **Widget catalog:** <https://raw.githubusercontent.com/wakilibaraka/Wijeti/main/catalog/widgets.json>
- **Hosted sources:** <https://github.com/wakilibaraka/Wijeti/tree/main/widgets/katikati>
- **Machine-readable mapping:** [`widgets.json`](widgets.json)

| KatiKati box | Wijeti widget | Category |
| --- | --- | --- |
| To-Do | Desktop To-Do | Productivity & Tasks |
| Scratch box | Quick Capture | Productivity & Tasks |
| Year progress | Year Progress | Productivity & Tasks |
| Word of the Day | Word of the Day | Minimal & Quotes |
| Disk box | Storage Glance | System & Telemetry |
| Sleep box | Keep Awake | System & Telemetry |

## Licensing

KatiKati is GPL-3.0. The Wijeti copies keep the same `GPL-3.0` license in their
`widget.json` manifests and are hosted in the same public repository; they are not
relicensed.

## Updating

Change the widget in `Wijeti/widgets/katikati/<slug>/`, then run:

```sh
bun Scripts/sync-community-widgets.mjs
bun Scripts/validate-catalog.mjs --check
```

Update `widgets.json` here if ids, categories or paths change. `Wijeti`'s
`catalog/guards.json` fails CI if the KatiKati count drops below six.
