# Specifications

Snapshots of the reverse-engineering specifications the apps are built from.

- `g80/SPEC.md` — G80 Utility 1.7.2. Machine-readable fixtures in `g80/resources/`
  (`examples.json`, `commands.json`). Paths in the spec under `decompiled/`, `tools/`
  and other `resources/` name files from the analysis workspace that were not copied,
  so they appear as plain text: vendor binaries, vendor artwork and decompiled vendor
  source stay out of this repository. Behaviour the analysis read from the original
  program is described in prose and byte tables.
- `postest/SPEC.md` — POS Printer Test V3.5C. The **partial** snapshot is
  preserved in commit `1a81067`. The author finished the static analysis
  during library development, so the current copy also covers NetMonitor,
  Auto Set IP and Driver Test. Hardware verification is still pending.
