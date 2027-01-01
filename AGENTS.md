# Working in this repository

- The app is `Apps/PrinterUtilities`: shared shell, connection bar, console and Settings at
  the top level, Home views in `Home/`, G80 Utility views in `G80/`, POS Printer Test views
  in `POS/`. The app opens on Home; the two tools sit under Advanced in the sidebar. Home's
  model is in `Sources/PrinterUtilitiesModel/Home`; it only reuses the tools' command
  builders (see `docs/home.md`). Protocol logic stays
  in `Sources/G80Core` and `Sources/POSTestCore`, the connection gate and USB auto-detect in
  `Sources/UtilitiesCore`, transports in `Sources/PrinterKit` and reusable views in
  `Sources/PrinterKitUI`. Reference snapshots live in `docs/specs`. Read
  `docs/architecture.md` before touching connections.
- Use `swift build`, `make test` and `make apps`. Edit `project.yml` and regenerate
  with XcodeGen. Leave generated Xcode projects and products untracked.
- Document public Swift APIs. Keep device I/O off the main actor and serialize
  transactions. Every write to the selected printer goes through `PortGate`. Detection
  reads descriptors only. Tests use fixtures, mock transports or loopback. Never open
  attached devices or submit jobs in tests.
- Use the English and Spanish string catalog. The language follows the system unless
  Settings sets one.
  Keep UI labels concise. Omit taglines, helper copy and secondary labels.
  Confirm destructive actions and never send on launch.
- Build commands, settings files, launch flags and the screenshot procedure are in
  `docs/development.md`. Screenshots use loopback or documentation addresses and must not
  show the capture Mac's own network address. The app icon's sources are in `docs/brand`;
  regenerate the bundled sample logos and receipts with `swift Scripts/make-samples.swift`.
  Never add vendor artwork, sample files, binaries or decompiled code.
- Keep `README.md` and `README.es.md` in step.
