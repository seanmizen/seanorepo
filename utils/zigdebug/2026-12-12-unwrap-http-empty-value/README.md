# std.http fetch unwraps an empty body error

## The bug

`std.http.Client.fetch` reads the response body. When that read fails, it
returns `response.bodyErr().?`. The body readers in `lib/std/http.zig` set
`body_err` only for errors of the HTTP framing (for example a bad chunk). They
pass a connection error through as `error.ReadFailed`, and they do not set
`body_err`. The connection keeps its error, and `Connection.getReadError()`
gives it. The doc comment of `Request.receiveHead` says so.

So when the connection fails in the body (a reset, or a cancel from
`std.Io`), `bodyErr()` is null, and `.?` unwraps null:

- Debug: a panic, `attempt to use null value`.
- ReleaseSmall (the tablet build): undefined behaviour. In this harness, the
  call returns a result with `status 0`, and no error.

The 2 lines are in `fetch()`:

| Source | Lines |
|---|---|
| Zig 0.17.0 (tag, commit `7647adab80dd088f4de3610fd245915a912eb6ad`) | 1846, 1864 |
| Zig master, commit `310a579efcaa4d7826276f07ca6cae501d841444` | 1854, 1872 |

The house panel has its own copy of `fetch` with the fix
(`apps/house/panel/src/netcall.zig`, REQ-HOUSE-056).

## The files

| File | What it is |
|---|---|
| `src/http_before.zig` | `lib/std/http/Client.zig` of Zig 0.17.0. Line 11 imports `std`, not `../std.zig`. The source URL and the MIT licence are at the end of the file, so the line numbers are the same as in the source. |
| `src/http_after.zig` | The same file, with the fix. |
| `fix.patch` | The fix, from `diff -u --label a/lib/std/http/Client.zig --label b/lib/std/http/Client.zig http_before.zig http_after.zig`. It applies to master with `patch -p1` (offset 8 lines). |
| `src/fault_server.zig` | A TCP/HTTP server on 127.0.0.1 (a free port) with scripted faults. |
| `src/probe.zig` | One `fetch` in one process: `probe <before\|after> <scenario>`. |
| `src/test_http.zig` | The scenarios against `http_before` and `http_after`, through the probe. |
| `src/test_panel.zig` | The scenarios against the panel's `netcall.zig`. |

### Why Zig 0.17.0 and not master

The ticket asked for the master `Client.zig`. That file does not compile with
the std of Zig 0.17.0. It sets `BodyWriter.client_request` and
`Reader.side`, and the `http.zig` of 0.17.0 does not have these fields. So
`http_before.zig` is the `Client.zig` of the 0.17.0 tag. Its `fetch()` is the
same as master's `fetch()`. The 2 lines with the bug are the same, and the fix
applies to both.

## The fix

At the 2 lines, return the body error. If there is no body error, return the
read error of the connection. If there is no connection error, return
`error.ReadFailed`. `FetchError` also includes `Connection.ReadError`,
because the compiler needs it.

```diff
-pub const FetchError = Uri.ParseError || RequestError || Request.ReceiveHeadError || error{
+pub const FetchError = Uri.ParseError || RequestError || Request.ReceiveHeadError || Connection.ReadError || error{
...
-            error.ReadFailed => return response.bodyErr().?,
+            error.ReadFailed => return if (response.bodyErr()) |e| e else req.connection.?.getReadError() orelse error.ReadFailed,
...
-        error.ReadFailed => return response.bodyErr().?,
+        error.ReadFailed => return if (response.bodyErr()) |e| e else req.connection.?.getReadError() orelse error.ReadFailed,
```

`getReadError()` itself unwraps `stream_reader.err.?`. This harness found no
case where that value is null after `error.ReadFailed`.

## The scenarios

| Scenario | The server | A stall? |
|---|---|---|
| `cl_reset` | The head (Content-Length: 1000), 10 bytes of the body, then a reset (RST) after 300 ms. | no |
| `chunked_reset` | The head (chunked), a part of the first chunk, then a reset after 300 ms. | no |
| `head_stall` | The head and 10 bytes of the body, then no more bytes. | yes |
| `drip` | A full answer, one byte each second. | yes |
| `silent` | It accepts the connection, and sends nothing. | yes |
| `tls_stall` | The same as `silent`. The client uses https, so the TLS handshake stops. | yes |
| `good` | A full answer: 200, `ok`. | no |

The probe cancels a call to a stalled server after 1 s, with `std.Io`. The
panel does the same (its time limit).

## How to run

Zig 0.17.0. From this folder:

```bash
zig build test --summary all
```

The panel tests need `apps/house/panel/src/netcall.zig`. If that file is not
there, `zig build test` writes a message and does not run them. To use a
different copy, give its path from this folder: `-Dnetcall=<path>`.

The tablet build, under qemu-arm:

```bash
zig build test -Dtarget=arm-linux-musleabihf -Dcpu=cortex_a7 -Doptimize=ReleaseSmall --summary all
```

If `qemu-arm` is not installed, the build writes a message and does not run
the tests. The test binaries run through binfmt_misc. Without binfmt_misc, add
`-fqemu`.

A probe can also run by itself. The probes are in `.zig-cache` after a build:

```bash
find .zig-cache -name 'probe-*' -type f
<probe-debug> before cl_reset
```

## Results

Zig 0.17.0, x86_64 Linux (WSL2), and arm-linux-musleabihf (cortex_a7,
ReleaseSmall) under qemu-arm. Both runs passed all tests: `test_http` 5 of
5, `test_panel` 6 of 6.

`before`, Debug (`cl_reset`, `chunked_reset`, `head_stall`): the probe stops
with SIGABRT.

```text
thread 232316 panic: attempt to use null value
...
src/http_before.zig:1864:54: 0x1626b44 in fetch (http_before.zig)
        error.ReadFailed => return response.bodyErr().?,
                                                     ^
```

The error return trace shows the connection error. It is `error.Canceled` for
`head_stall` and a failed `net_read` for the reset scenarios.

`before`, ReleaseSmall (x86_64 and arm): no panic, and no error. Each of the 3
scenarios gives `result: status 0`. The caller gets a result for a request
that failed.

`after`, Debug and ReleaseSmall (x86_64 and arm):

| Scenario | Result |
|---|---|
| `cl_reset` | `error.ConnectionResetByPeer` |
| `chunked_reset` | `error.ConnectionResetByPeer` |
| `head_stall` (cancel after 1 s) | `error.Canceled` |

Faults before the body give an error in both `before` and `after`: `drip`
and `silent` give `error.ReadFailed`, and `tls_stall` gives
`error.Canceled`.

`test_panel` (the panel's `netcall.fetchWithin`, limit 1 s): each scenario
gives `error.ReadFailed` (the 2 reset scenarios) or `error.Timeout` (the 4
stall scenarios) in less than 3 s. The next call with the same client gives
status 200. These results use `netcall.zig` of the REQ-HOUSE-056 change.

## Bug report text for codeberg.org/ziglang/zig

Sean files the report. Text:

> **std.http.Client.fetch: `bodyErr().?` unwraps null when the connection fails in the body**
>
> Zig 0.17.0 and master (310a579efcaa4d7826276f07ca6cae501d841444).
>
> `fetch()` handles `error.ReadFailed` from the body reader with
> `return response.bodyErr().?` (master lib/std/http/Client.zig lines 1854
> and 1872). The body readers in lib/std/http.zig (`contentLengthStream`,
> `chunkedStream`) pass a `ReadFailed` of the connection through, and do not
> set `body_err`. The connection error is in `Connection.getReadError()`. So
> a connection reset in the body, or a cancel of the fetch task by `std.Io`,
> makes `bodyErr()` null:
>
> - Debug: `panic: attempt to use null value` at the `.?`.
> - ReleaseSmall: undefined behaviour. In our test, `fetch` returned a
>   `FetchResult` with status 0, and no error.
>
> To reproduce: a server sends `HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\n`
> and 10 bytes, waits 300 ms, then closes with SO_LINGER 0 (RST). Call
> `client.fetch` with a `response_writer`. A chunked body gives the same
> result. So does a server that stops after the head, when the caller
> cancels the fetch task.
>
> Suggested fix (the same at both lines):
>
> ```zig
> error.ReadFailed => return if (response.bodyErr()) |e| e else req.connection.?.getReadError() orelse error.ReadFailed,
> ```
>
> and add `Connection.ReadError` to `FetchError`. With this change, the same
> tests give `error.ConnectionResetByPeer` and `error.Canceled`.

Attach `fix.patch` to the report.

## A check with a tablet

Not done in this case. A check before a release needs a standalone fault
server on the PC and a tablet that uses the PC as its server. This case has
no standalone server.
