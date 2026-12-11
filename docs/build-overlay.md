# Build overlay

This repository builds and runs on its own. A build can also add a private
overlay: extra sources and a package that are not in this repository.

## What the public build has

`DuckStudio/Sources/PlanApproval.swift` is a place for a signed approval step
on the practice duck. In this repository's own build no approver is installed,
`PlanApproval.approver` is nil, and a practice step waits for Go or counts
down as before.

## What an overlay adds

An overlay is a folder with two things:

- `Overlay/`: Swift sources compiled into the app target. One of them defines
  `BuildOverlay.install()`, which the app calls at launch when the
  `DUCKSTUDIO_OVERLAY` compilation condition is set.
- `project.overlay.yml`: an xcodegen spec that includes `project.yml` and adds
  the sources, any packages, and the compilation condition.

The build scripts look for the overlay beside this checkout, at
`../duck-studio-private`, or at the path in `DUCK_OVERLAY`. When it is there,
`scripts/mac_compile_check.py` and `scripts/mac_archive_upload.py` copy its
committed files into `DuckStudio/` on the build Mac and generate the project
from `project.overlay.yml`. Both print `overlay: on` or `overlay: off`.
`--no-overlay` builds this repository alone.

`DuckStudio/Overlay/` and `DuckStudio/project.overlay.yml` are gitignored here.
Overlay sources are never committed to this repository.

## Checking both

A change to `PlanApproval.swift` or to the code that calls it has to compile
both ways:

    python3 scripts/mac_compile_check.py --worktree --no-overlay
    python3 scripts/mac_compile_check.py --worktree
