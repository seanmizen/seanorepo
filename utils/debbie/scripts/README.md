# scripts

This directory gives permanent paths to debbie scripts. A debbie generation is
in a dated directory, and that path changes with each new generation. A path in
this directory does not change, so other tools and documents can link to it.

A script here only runs the script of the current generation. It has almost no
source of its own. Put all changes in the dated directory.

| Script | Runs |
|---|---|
| `setup-developer-environment.sh` | `2026-09-17/payload/setup-developer-environment.sh` |

When a new generation becomes current, change `GENERATION` in each script and
the table above.

The production scripts in a generation do not use this directory. They use the
files of their own generation.
