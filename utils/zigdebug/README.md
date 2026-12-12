# zigdebug

PC harnesses for bugs in Zig and in the Zig code of this repo. Each harness
runs on a PC, with no tablet.

Each case has its own dated folder. Each folder is complete by itself: it has
its own `build.zig`, its own README and its own copy of the code under test.
When a second case needs code from a first case (for example
`fault_server.zig`), move that code to `utils/zigdebug/common/`.

## Cases

- [2026-12-12-unwrap-http-empty-value](2026-12-12-unwrap-http-empty-value/README.md):
  `std.http.Client.fetch` unwraps an empty `bodyErr()` when the connection
  fails in the body. A fault server shows the panic, tests the fix, and tests
  the panel's `netcall.zig`.
