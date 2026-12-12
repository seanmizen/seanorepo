//! house-panel: fetch the dashboard JSON and draw it on /dev/fb0.
//!
//!   house-panel [--url URL] [--fb /dev/fb0]     run on the panel
//!   house-panel --base https://home.seanmizen.com [--token-file F]
//!                                               the house service: with a
//!                                               kiosk token, the dashboard;
//!                                               with none, the public view
//!   house-panel --png out.png [--url URL]       draw one frame to a PNG
//!               [--page N] [--district N] [--auto] [--version v0.1.0]
//!
//!   house-panel --png out.png --setup list|list-away|entry|other|connecting|ok|fail|forget|forgetting|forget-fail|forgotten [--scroll N]
//!                                               draw a Wi-Fi setup screen
//!   house-panel --png out.png --screen menu|menu-demo|games|about|pong|pong-start|snake|snake-start|snake-over
//!               [--version v0.1.0] [--scroll N] draw the settings menu (with
//!                                               7 demo rows: menu-demo), the
//!                                               Games or About screen, a
//!                                               Pong frame or a Snake screen.
//!                                               --scroll N scrolls the menu
//!                                               N px (the end stops it).
//!   house-panel --png out.png --screen brightness[:N]
//!                                               draw the brightness screen
//!                                               at step N (1 to 5)
//!   house-panel --png out.png --screen sensor-guide[:N]
//!                                               draw frame N (1 to 11) of the
//!                                               sensor guide (REQ-HOUSE-032)
//!   house-panel --bench                         time the Pong and Snake frames
//!   house-panel --best-file F                   keep this tablet's best Snake
//!                                               score in F (/cfg/snake-best)
//!   house-panel --flags-file F                  keep the last good copy of
//!                                               this tablet's flags in F
//!                                               (/cfg/panel-flags.json)
//!   house-panel --brightness-file F             keep the screen brightness
//!                                               step in F
//!                                               (/cfg/panel-brightness)
//!   house-panel --png out.png --show-id aaaa    draw the tablet id (the
//!                                               flag show-id)
//!   house-panel --png out.png --screen sensors|sensors-empty|sensors-many|sensor-rename|sensor-remove|sensor-clear
//!                                               draw the Sensors screen
//!   house-panel --png out.png --screen pair-scanning|pair-not-found|pair-connecting|pair-name|pair-waiting|pair-waiting-long|pair-done|pair-failed|pair-no-wifi
//!                                               draw a screen of "Add sensor"
//!   house-panel --png out.png --screen panel-sensors:N[:G[:P[:R[:X]]]]
//!                                               the panel with N demo sensors
//!                                               and no server data (group G
//!                                               of the cards, metric P, range
//!                                               R: 0 48h, 1 7d, 2 30d; X
//!                                               "back": the bar of the return
//!                                               to 48h, X "Kd": K days of
//!                                               demo data, not 40)
//!   house-panel --sensors-file F --history-file F --year-file F
//!                                               keep this tablet's sensors in
//!                                               F (/cfg/sensors.json), their
//!                                               48 h history in F
//!                                               (/cfg/sensor-history.bin) and
//!                                               their year of hours in F
//!                                               (/cfg/sensor-year.bin)
//!   house-panel --png out.png --screen phone    draw "Open on your phone"
//!                                               (REQ-HOUSE-042)
//!   house-panel --http-port N                   serve the web page on port N
//!                                               (80. 0: no web page)
//!   house-panel --serve-demo [--http-port N] [--url URL]
//!                                               only the web page, with
//!                                               made-up sensor readings, a
//!                                               made-up Electricity card and
//!                                               the dashboard of URL (a PC)
//!   house-panel --png out.png --screen energy-none|energy-add|energy-checking|energy-wrong|energy-no-answer|energy-no-meter|energy-set|energy-remove
//!                                               draw a screen of Energy
//!                                               (REQ-HOUSE-050)
//!   house-panel --png out.png --screen panel-energy[:N[:G[:P[:R[:back]]]]]
//!                                               the panel with N demo sensors
//!                                               and a demo Electricity card
//!                                               (group G of the cards, metric
//!                                               P of each card, range R: 0
//!                                               48h, 1 7d, 2 30d; "back": the
//!                                               bar of the return to 48h)
//!   house-panel --energy-file F                 keep the Bright account in F
//!                                               (/cfg/energy.json, mode 0600)
//!   house-panel --glow-base URL                 the Glow API (a test server on
//!                                               this machine: http://127.0.0.1:N/...)
//!
//! A tap on a room card shows that card's next metric, and a tap on the
//! District box shows its next page (REQ-HOUSE-011). The auto button (top
//! right) turns auto mode on or off. In auto mode, the cards and the
//! District box turn to their next page every `rotate_s` seconds
//! (REQ-HOUSE-012). Auto mode is off at the start (REQ-HOUSE-013).
//!
//! A tap on the cog (top right), or a long press (2 s) on the status corner,
//! opens the settings menu (menu.zig, REQ-HOUSE-019). The menu scrolls
//! (REQ-HOUSE-044). From the menu: Wi-Fi setup (setup.zig), Brightness,
//! About, and Games: Pong (pong.zig, REQ-HOUSE-020) and Snake (snake.zig,
//! REQ-HOUSE-022). Wi-Fi setup also opens by itself when
//! /tmp/wifi-state is not "ok" (init writes it).
//!
//! Snake keeps this tablet's best score in --best-file. No score goes to a
//! server (REQ-HOUSE-023).
//!
//! Sensors (REQ-HOUSE-034 to REQ-HOUSE-038): the Sensors row of the menu
//! adds, renames and removes the tablet's Shelly H&T sensors
//! (sensor_screen.zig, pairing.zig). The panel receives their readings on
//! port sensors.port (`Hub`), and shows them as room cards. The readings
//! stay on the tablet.
//!
//! With --base, the panel reads this tablet's flags (flags.zig) from
//! /api/house/netthings/config at the start and then each hour, with the
//! TLS check of the HTTP client. It keeps the last good copy in
//! --flags-file, for a start with no network (REQ-HOUSE-031).
//!
//! The menu sets the screen brightness (brightness.zig). The panel keeps
//! the step in --brightness-file and sets it at the start (REQ-HOUSE-033).
//! With the tick box on, a tap gives full brightness for 30 s
//! (REQ-HOUSE-039).
//!
//! The tablet serves a web page on port 80 (web.zig, REQ-HOUSE-040): the
//! same view, live, and the sensor history as CSV. The server runs on its
//! own thread. The menu row "Open on your phone" shows its address as a QR
//! code (phone.zig, REQ-HOUSE-042).
//!
//! The Energy row of the menu adds a Bright account (energy_screen.zig,
//! REQ-HOUSE-050). A worker on its own thread logs in to the Glow API and
//! reads the usage (energy.zig, REQ-HOUSE-052). The Electricity and Gas
//! cards show after the sensor cards (REQ-HOUSE-049).

const std = @import("std");
const linux = std.os.linux;
const cv = @import("canvas.zig");
const model = @import("model.zig");
const view = @import("view.zig");
const png = @import("png.zig");
const setup = @import("setup.zig");
const menu = @import("menu.zig");
const pong = @import("pong.zig");
const snake = @import("snake.zig");
const flags = @import("flags.zig");
const sensor_guide = @import("sensor_guide.zig");
const bright = @import("brightness.zig");
const sensors = @import("sensors.zig");
const pairing = @import("pairing.zig");
const sensor_screen = @import("sensor_screen.zig");
const web = @import("web.zig");
const phone = @import("phone.zig");
const energy = @import("energy.zig");
const energy_screen = @import("energy_screen.zig");
const durable = @import("durable.zig");
const netcall = @import("netcall.zig");
const heartbeat = @import("heartbeat.zig");

/// The view as WebAssembly, gzip (build.zig makes it from src/wasm.zig).
const wasm_gz = @embedFile("house-panel.wasm.gz");

const fetch_every_s = 30;
const rotate_s = 12;
const long_press_ms = 2000;
/// Pong draws a frame every 16 ms (60 per second) when a frame costs
/// less than that (REQ-HOUSE-020).
const frame_ms = 16;
/// The status corner (top right): a long press there opens the settings menu.
const status_corner = [4]i32{ 690, 0, 110, 48 };
/// The panel reads its flags this often (REQ-HOUSE-031), and again after
/// flags_retry_s when a read fails.
const flags_every_s = 3600;
const flags_retry_s = 300;

/// Where the panel gets its JSON. With `base`, the URL comes from the token:
/// a kiosk token reads /api/house/dashboard, no token reads /api/house/public.
const Source = struct {
    url: []const u8,
    /// "Bearer <token>", or null.
    auth: ?[]const u8 = null,
    base: ?[]const u8 = null,
    url_buf: [256]u8 = undefined,
    auth_buf: [160]u8 = undefined,
    /// The address last sent to /api/house/hello.
    hello_ip: [16]u8 = undefined,
    hello_len: usize = 0,
    /// The image version (v0.1.4+1) for /api/house/hello (REQ-HOUSE-026).
    version: []const u8 = "",

    fn init(s: *Source, base: []const u8, token_file: [*:0]const u8) void {
        s.base = base;
        var tb: [128]u8 = undefined;
        const tok = readSmall(token_file, &tb) orelse "";
        if (tok.len > 0) {
            s.auth = std.fmt.bufPrint(&s.auth_buf, "Bearer {s}", .{tok}) catch null;
        }
        s.setUrl();
    }

    fn setUrl(s: *Source) void {
        const path = if (s.auth != null) "/api/house/dashboard" else "/api/house/public";
        s.url = std.fmt.bufPrint(&s.url_buf, "{s}{s}", .{ s.base.?, path }) catch s.base.?;
    }

    /// The server refused the token (revoked): show the public view.
    fn dropToken(s: *Source) void {
        if (s.base == null or s.auth == null) return;
        std.debug.print("house-panel: the server refused the token: public view\n", .{});
        s.auth = null;
        s.setUrl();
    }
};

const Data = struct {
    arena: std.heap.ArenaAllocator,
    dash: model.Dashboard,
    /// Monotonic seconds when it was fetched.
    at: i64,
    /// The JSON as the server sent it, for the web page (/api/view).
    raw: []const u8,
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());

    var url: []const u8 = "http://10.0.2.2:4111/api/house/dashboard";
    var base: ?[]const u8 = null;
    var token_file: [:0]const u8 = "/etc/panel-token";
    var best_file: [:0]const u8 = "/cfg/snake-best";
    var flags_file: [:0]const u8 = "/cfg/panel-flags.json";
    var brightness_file: [:0]const u8 = "/cfg/panel-brightness";
    var sensors_file: [:0]const u8 = "/cfg/sensors.json";
    var history_file: [:0]const u8 = "/cfg/sensor-history.bin";
    var year_file: [:0]const u8 = "/cfg/sensor-year.bin";
    // The Bright account (REQ-HOUSE-051) and the Glow API.
    var energy_file: [:0]const u8 = "/cfg/energy.json";
    // The heartbeat for the panel watchdog (REQ-HOUSE-057).
    var heartbeat_file: [:0]const u8 = "/tmp/panel-alive";
    var glow_base: []const u8 = energy.default_base;
    var login_test: ?[2][]const u8 = null;
    // A developer tool: give a JSON file of history to the running panel
    // (REQ-HOUSE-047).
    var import_file: ?[:0]const u8 = null;
    var png_id: []const u8 = "";
    var fb_path: [:0]const u8 = "/dev/fb0";
    var png_out: ?[]const u8 = null;
    var png_page: usize = 0;
    var png_district: usize = 0;
    var png_auto = false;
    // --age N: the data age for the status (seconds; "offline": none).
    var png_age: ?i64 = 0;
    var setup_demo: ?[]const u8 = null;
    var demo_scroll: i32 = 0;
    var screen_demo: ?[]const u8 = null;
    var bench = false;
    var http_port: u16 = web.default_port;
    var serve_demo = false;
    // The image version, for the header (REQ-HOUSE-018). --version overrides
    // /etc/netthings-version (for a PC run or a PNG check).
    var ver_buf: [256]u8 = undefined;
    const ver_file = readSmall("/etc/netthings-version", &ver_buf) orelse "";
    var version: []const u8 = view.versionFrom(ver_file);
    // The whole semver (the header shows at most view.max_version
    // characters), for /api/house/hello (REQ-HOUSE-026).
    var ver_it = std.mem.tokenizeAny(u8, ver_file, " \t\r\n");
    _ = ver_it.next();
    const hello_version = ver_it.next() orelse "";
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (i + 1 < args.len and std.mem.eql(u8, a, "--url")) {
            i += 1;
            url = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--base")) {
            i += 1;
            base = std.mem.trimEnd(u8, args[i], "/");
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--token-file")) {
            i += 1;
            token_file = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--best-file")) {
            i += 1;
            best_file = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--flags-file")) {
            i += 1;
            flags_file = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--brightness-file")) {
            i += 1;
            brightness_file = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--sensors-file")) {
            i += 1;
            sensors_file = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--import-history")) {
            i += 1;
            import_file = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--energy-file")) {
            i += 1;
            energy_file = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--heartbeat-file")) {
            i += 1;
            heartbeat_file = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--glow-base")) {
            i += 1;
            glow_base = args[i];
        } else if (i + 2 < args.len and std.mem.eql(u8, a, "--glow-login-test")) {
            // Hidden: a test of the login to Glow (REQ-HOUSE-051).
            login_test = .{ args[i + 1], args[i + 2] };
            i += 2;
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--history-file")) {
            i += 1;
            history_file = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--year-file")) {
            i += 1;
            year_file = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--show-id")) {
            i += 1;
            png_id = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--fb")) {
            i += 1;
            fb_path = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--png")) {
            i += 1;
            png_out = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--page")) {
            i += 1;
            png_page = std.fmt.parseInt(usize, args[i], 10) catch 0;
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--district")) {
            i += 1;
            png_district = std.fmt.parseInt(usize, args[i], 10) catch 0;
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--version")) {
            i += 1;
            version = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--age")) {
            i += 1;
            png_age = if (std.mem.eql(u8, args[i], "offline")) null else std.fmt.parseInt(i64, args[i], 10) catch 0;
        } else if (std.mem.eql(u8, a, "--auto")) {
            png_auto = true;
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--setup")) {
            i += 1;
            setup_demo = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--screen")) {
            i += 1;
            screen_demo = args[i];
        } else if (std.mem.eql(u8, a, "--bench")) {
            bench = true;
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--http-port")) {
            i += 1;
            http_port = std.fmt.parseInt(u16, args[i], 10) catch web.default_port;
        } else if (std.mem.eql(u8, a, "--serve-demo")) {
            serve_demo = true;
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--scroll")) {
            i += 1;
            demo_scroll = std.fmt.parseInt(i32, args[i], 10) catch 0;
        }
    }

    // The password goes only to the Glow API, or to a test server on this
    // machine (REQ-HOUSE-051).
    if (!energy.baseAllowed(glow_base)) {
        std.debug.print("house-panel: --glow-base must be {s} or http://127.0.0.1:<port>/...\n", .{energy.default_base});
        std.process.exit(1);
    }
    if (!std.mem.endsWith(u8, glow_base, "/")) glow_base = try std.fmt.allocPrint(init.arena.allocator(), "{s}/", .{glow_base});

    var client: std.http.Client = .{ .allocator = gpa, .io = io };
    defer client.deinit();
    if (login_test) |lt| return glowLoginTest(&client, glow_base, lt[0], lt[1]);
    var src: Source = .{ .url = url, .version = hello_version };
    if (base) |b| src.init(b, token_file.ptr);

    if (import_file) |f| return importHistory(f, sensors_file);

    if (bench) {
        try benchCards(gpa);
        try benchPong(gpa);
        return benchSnake(gpa);
    }

    if (serve_demo) return serveDemo(gpa, &client, &src, http_port);

    if (png_out) |out| if (screen_demo) |which| {
        var pixels: [view.W * view.H]u32 = undefined;
        const c: cv.Canvas = .{ .pixels = &pixels, .width = view.W, .height = view.H, .stride = view.W };
        if (std.mem.eql(u8, which, "pong")) {
            var g = pong.demo(0);
            g.drawAll(c, 0);
        } else if (std.mem.eql(u8, which, "pong-start")) {
            var g = pong.Game.init(0);
            g.drawAll(c, 0);
        } else if (std.mem.eql(u8, which, "snake")) {
            var g = snake.demo(0);
            g.drawAll(c);
        } else if (std.mem.eql(u8, which, "snake-start")) {
            var g = snake.Game.init(0, 30);
            g.drawAll(c);
        } else if (std.mem.eql(u8, which, "snake-over")) {
            var g = snake.demoOver(0);
            g.drawAll(c);
        } else if (demoEnergy(c, which, version)) {
            // A screen of Energy, or the panel with the Energy card
            // (REQ-HOUSE-049, REQ-HOUSE-050).
        } else if (demoSensors(c, which, version)) {
            // A screen of the sensors (REQ-HOUSE-034 to REQ-HOUSE-037).
        } else if (std.mem.startsWith(u8, which, "sensor-guide")) {
            // "sensor-guide:N": frame N, 1 to n_frames (the default is 1),
            // with a demo status line.
            const n = if (std.mem.indexOfScalar(u8, which, ':')) |k| std.fmt.parseInt(usize, which[k + 1 ..], 10) catch 1 else 1;
            var g = sensor_guide.Guide.open(0);
            g.status = "Scanning for your sensor...";
            sensor_guide.draw(&g, c, sensor_guide.frameStart(std.math.clamp(n, 1, sensor_guide.n_frames) - 1));
        } else {
            var info: menu.Info = .{};
            info.name.set("netthings-1");
            info.version.set(version);
            info.image.set("netthings v0.1.1 2026-12-04T18:00Z kernel 6.12.118-bootmap");
            info.ip.set("10.9.8.154");
            info.ssid.set("example-net");
            var m = menu.Menu.open(info, 0);
            if (std.mem.eql(u8, which, "about")) m.screen = .about;
            if (std.mem.eql(u8, which, "games")) m.screen = .games;
            // "menu-demo": seven rows, to see the scroll (REQ-HOUSE-044).
            if (std.mem.eql(u8, which, "menu-demo")) m.list = &menu.demo_entries;
            m.scrollTo(demo_scroll);
            if (std.mem.eql(u8, which, "phone")) {
                m.screen = .phone;
                m.info.ip.set("192.0.2.10");
            }
            if (std.mem.startsWith(u8, which, "brightness")) {
                // "brightness:N": step N, 1 to 5 (the default is 4).
                // "brightness:N:off": the tick box is off.
                m.screen = .brightness;
                if (std.mem.indexOfScalar(u8, which, ':')) |k| {
                    const a = which[k + 1 ..];
                    m.info.brightness = if (bright.parse(a[0 .. std.mem.indexOfScalar(u8, a, ':') orelse a.len])) |v| v.step else 4;
                }
                m.info.boost = !std.mem.endsWith(u8, which, ":off");
            }
            menu.draw(&m, c);
        }
        var aw: std.Io.Writer.Allocating = .init(gpa);
        defer aw.deinit();
        try png.write(&aw.writer, &pixels, view.W, view.H, view.W);
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out, .data = aw.written() });
        return;
    };

    if (png_out) |out| if (setup_demo) |which| {
        var pixels: [view.W * view.H]u32 = undefined;
        const c: cv.Canvas = .{ .pixels = &pixels, .width = view.W, .height = view.H, .stride = view.W };
        var su = demoSetup(which, demo_scroll);
        setup.draw(&su, c, 1200);
        var aw: std.Io.Writer.Allocating = .init(gpa);
        defer aw.deinit();
        try png.write(&aw.writer, &pixels, view.W, view.H, view.W);
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out, .data = aw.written() });
        return;
    };

    if (png_out) |out| {
        var data = try fetch(gpa, &client, &src);
        defer data.arena.deinit();
        var pixels: [view.W * view.H]u32 = undefined;
        const c: cv.Canvas = .{ .pixels = &pixels, .width = view.W, .height = view.H, .stride = view.W };
        const local = data.dash.now + @as(i64, data.dash.tz_offset_min) * 60;
        view.draw(c, &data.dash, .{ .local_s = local, .server_now = data.dash.now, .data_age_s = png_age, .page = .{ png_page, png_page, png_page }, .district = png_district, .auto = png_auto, .version = version, .tablet_id = png_id });
        var aw: std.Io.Writer.Allocating = .init(gpa);
        defer aw.deinit();
        try png.write(&aw.writer, &pixels, view.W, view.H, view.W);
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out, .data = aw.written() });
        return;
    }

    heart.path = heartbeat_file;
    heart.beat.pid = linux.getpid();
    try runPanel(gpa, io, &client, &src, fb_path, version, best_file, flags_file, brightness_file, sensors_file, history_file, year_file, energy_file, glow_base, http_port);
}

// ---- the web page (REQ-HOUSE-040) ------------------------------------------------

/// Start the web server on its own thread. A port that is in use (or no
/// right to use it) leaves the panel with no web page, and the panel goes on.
fn startWeb(gpa: std.mem.Allocator, site: *web.Site, port: u16) void {
    if (port == 0) return;
    const fd = web.Server.listen(port) catch |err| {
        std.debug.print("house-panel: web: port {d}: {s}\n", .{ port, @errorName(err) });
        return;
    };
    const s = gpa.create(web.Server) catch return;
    s.* = .{ .fd = fd, .site = site };
    s.start() catch |err| {
        std.debug.print("house-panel: web: thread: {s}\n", .{@errorName(err)});
        return;
    };
    std.debug.print("house-panel: web page on port {d}\n", .{port});
}

/// Only the web page, on a PC: two made-up sensors (their cards and their
/// readings), and the dashboard of --url each fetch_every_s.
fn serveDemo(gpa: std.mem.Allocator, client: *std.http.Client, src: *Source, port: u16) !void {
    const store = try gpa.create(sensors.Store);
    demoStore(store, 2, wallS());
    const store_share = try gpa.create(sensors.Share);
    store_share.* = .{};
    store_share.put(store);
    var share: web.ViewShare = .{};
    const eshare = try gpa.create(energy.Share);
    eshare.* = .{};
    const edata = try gpa.create(energy.Data);
    energy.demoData(edata, wallS(), false);
    eshare.put(edata);
    var site: web.Site = .{ .history = store_share.history(), .store = store_share, .energy = eshare, .view = &share, .wasm_gz = wasm_gz };
    startWeb(gpa, &site, port);
    while (true) {
        if (fetch(gpa, client, src)) |d| {
            var data = d;
            share.put(data.raw, data.at);
            data.arena.deinit();
        } else |err| std.debug.print("house-panel: fetch failed: {s}\n", .{@errorName(err)});
        sleepMs(fetch_every_s * 1000);
    }
}

/// The `.local` name of the web page, from the file of the mDNS responder.
fn localName(buf: *[64]u8) []const u8 {
    var nb: [512]u8 = undefined;
    for (phone.names_files) |f| if (readSmall(f, &nb)) |text| return phone.localName(text, buf);
    return phone.default_name;
}

/// Time Snake frames on this machine, as benchPong does. A simple player
/// steers. A new game starts when one ends.
/// The time of one full build of the series of 12 sensor cards on 30d
/// and on 7d, with a full year of demo hours (REQ-HOUSE-055). The panel
/// keeps the series (sensors.Cards), so a full build occurs at most at
/// each new hour, range, rename or remove.
fn benchCards(gpa: std.mem.Allocator) !void {
    const now_s: i64 = 1_796_000_000;
    const store = try gpa.create(sensors.Store);
    defer gpa.destroy(store);
    const year = try gpa.create(sensors.Year);
    defer gpa.destroy(year);
    const cs = try gpa.create(sensors.Cards);
    defer gpa.destroy(cs);
    demoStore(store, sensors.max_sensors, now_s);
    demoYear(store, year, now_s, 366);
    for ([_]u8{ 2, 1 }) |range| {
        const runs = 20;
        var best: i64 = std.math.maxInt(i64);
        for (0..runs) |_| {
            cs.* = .{};
            const t0 = nowNs();
            _ = cs.buildRange(store, now_s, now_s, 48, range, true);
            best = @min(best, nowNs() - t0);
        }
        // The cached build: no change.
        const t1 = nowNs();
        _ = cs.buildRange(store, now_s, now_s, 48, range, true);
        const cached = nowNs() - t1;
        std.debug.print("cards {s}: a full build of {d} sensors {d} us (best of {d}), a build with no change {d} us\n", .{ if (range == 2) "30d" else "7d", store.n, @divTrunc(best, 1000), runs, @divTrunc(cached, 1000) });
    }
}

fn benchSnake(gpa: std.mem.Allocator) !void {
    const back = try gpa.alloc(u32, view.W * view.H);
    defer gpa.free(back);
    const front = try gpa.alloc(u32, view.W * view.H);
    defer gpa.free(front);
    const c: cv.Canvas = .{ .pixels = back, .width = view.W, .height = view.H, .stride = view.W };
    const fb: Fb = .{ .mem = front, .width = view.W, .height = view.H, .stride = view.W };
    const frames = 4000;
    var g = snake.Game.init(0, 0);
    _ = g.update(&.{.{ .id = 1, .x = 300, .y = 300 }}, 0);
    g.drawAll(c);
    var t0 = nowNs();
    var px: u64 = 0;
    var worst: i64 = 0;
    var k: i64 = 1;
    while (k <= frames) : (k += 1) {
        const t = k * 16;
        const f0 = nowNs();
        g.autoSteer();
        // A finger stays down, so the game does not go idle. A new id
        // starts the next game after one ends.
        _ = g.update(&.{.{ .id = @intCast(1 + @divTrunc(k, 200)), .x = 300, .y = 300 }}, t);
        var rects: [16][4]i32 = undefined;
        const n = g.drawChanged(c, &rects);
        for (rects[0..n]) |r| {
            blitRect(fb, back, r);
            px += @intCast(r[2] * r[3]);
        }
        worst = @max(worst, nowNs() - f0);
    }
    const changed = nowNs() - t0;
    t0 = nowNs();
    k = 1;
    while (k <= frames) : (k += 1) {
        g.drawAll(c);
        blit(fb, back);
    }
    const full = nowNs() - t0;
    std.debug.print("snake: {d} frames. changed cells: {d} ns/frame (worst {d} us), {d} px/frame. full frame: {d} us/frame.\n", .{ frames, @divTrunc(changed, frames), @divTrunc(worst, 1000), px / frames, @divTrunc(full, frames * 1000) });
}

/// Time Pong frames on this machine: a full draw, and the areas that change
/// (the tablet's way). Both sides play by themselves. The copy to the
/// framebuffer is a memcpy to a second buffer here.
fn benchPong(gpa: std.mem.Allocator) !void {
    const back = try gpa.alloc(u32, view.W * view.H);
    defer gpa.free(back);
    const front = try gpa.alloc(u32, view.W * view.H);
    defer gpa.free(front);
    const c: cv.Canvas = .{ .pixels = back, .width = view.W, .height = view.H, .stride = view.W };
    const fb: Fb = .{ .mem = front, .width = view.W, .height = view.H, .stride = view.W };
    const frames = 2000;
    var g = pong.Game.init(0);
    _ = g.update(&.{.{ .id = 1, .x = 10, .y = 200 }}, 0);
    g.drawAll(c, 0);
    var t0 = nowNs();
    var px: u64 = 0;
    var k: i64 = 1;
    while (k <= frames) : (k += 1) {
        const t = 4000 + k * 16;
        _ = g.update(&.{}, t);
        var rects: [8][4]i32 = undefined;
        const n = g.drawChanged(c, t, &rects);
        for (rects[0..n]) |r| {
            blitRect(fb, back, r);
            px += @intCast(r[2] * r[3]);
        }
    }
    const changed = nowNs() - t0;
    t0 = nowNs();
    k = 1;
    while (k <= frames) : (k += 1) {
        const t = 4000 + (frames + k) * 16;
        _ = g.update(&.{}, t);
        g.drawAll(c, t);
        blit(fb, back);
    }
    const full = nowNs() - t0;
    std.debug.print("pong: {d} frames. changed areas: {d} us/frame, {d} px/frame. full frame: {d} us/frame.\n", .{ frames, @divTrunc(changed, frames * 1000), px / frames, @divTrunc(full, frames * 1000) });
}

/// The client reads the clock once, when it loads the CA bundle, and checks
/// each later certificate against that time. Set the time again before each
/// fetch, so the panel accepts a certificate that became valid after it
/// started (REQ-HOUSE-027). The bundle stays loaded: `now` is set only after
/// the first load.
fn refreshTlsTime(client: *std.http.Client) void {
    if (client.now != null) client.now = std.Io.Clock.real.now(client.io);
}

fn fetch(gpa: std.mem.Allocator, client: *std.http.Client, src: *Source) !Data {
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(a);
    refreshTlsTime(client);
    heart.step("fetch-dashboard");
    const res = try netcall.fetch(client, .{
        .location = .{ .url = src.url },
        .response_writer = &aw.writer,
        .headers = .{ .authorization = if (src.auth) |h| .{ .override = h } else .default },
    });
    if (res.status == .unauthorized or res.status == .forbidden) {
        src.dropToken();
        return error.TokenRefused;
    }
    if (res.status != .ok) return error.HttpStatus;
    // The trial boot passes when the API answers (init, nt.boot=try).
    _ = writeSmall("/tmp/hello-ok", "");
    sayHello(client, src);
    const dash = try std.json.parseFromSliceLeaky(model.Dashboard, a, aw.written(), .{ .ignore_unknown_fields = true });
    return .{ .arena = arena, .dash = dash, .at = nowS(), .raw = aw.written() };
}

/// Tell the server this tablet's LAN address and image version
/// (GET /api/house/hello?ip=&version=), once for each new address. Only
/// with a token: the route needs one. The devices page shows the version
/// (REQ-HOUSE-026).
fn sayHello(client: *std.http.Client, src: *Source) void {
    const b = src.base orelse return;
    const auth = src.auth orelse return;
    var ib: [32]u8 = undefined;
    const ip = readSmall("/tmp/wifi-ip", &ib) orelse return;
    if (ip.len > src.hello_ip.len) return;
    if (std.mem.eql(u8, ip, src.hello_ip[0..src.hello_len])) return;
    var ub: [320]u8 = undefined;
    // The version in a URL: "+" is "%2B". Other characters than
    // [0-9A-Za-z.] are not sent.
    var vb: [96]u8 = undefined;
    var vw: std.Io.Writer = .fixed(&vb);
    for (src.version) |c| switch (c) {
        '0'...'9', 'A'...'Z', 'a'...'z', '.' => vw.writeByte(c) catch break,
        '+' => vw.writeAll("%2B") catch break,
        else => {},
    };
    const u = std.fmt.bufPrint(&ub, "{s}/api/house/hello?ip={s}&version={s}", .{ b, ip, vw.buffered() }) catch return;
    var sink: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&sink);
    heart.step("hello");
    const res = netcall.fetch(client, .{ .location = .{ .url = u }, .response_writer = &w, .headers = .{ .authorization = .{ .override = auth } } }) catch return;
    if (res.status != .ok) return;
    @memcpy(src.hello_ip[0..ip.len], ip);
    src.hello_len = ip.len;
    std.debug.print("house-panel: hello: {s}\n", .{ip});
}

/// The flags of this tablet (flags.zig, REQ-HOUSE-031). The panel reads
/// them at the start and then each hour. Only the panel reads them: its
/// HTTP client checks the TLS certificate, and the busybox wget of
/// nt-update does not.
const TabletConfig = struct {
    id_buf: [4]u8 = undefined,
    /// "aaaa" from the name netthings-aaaa. Empty: no id, no flags.
    id: []const u8 = "",
    flags: flags.Flags = .{},
    /// Monotonic seconds of the next read.
    next_s: i64 = 0,
    file: [:0]const u8,

    /// The id from the host name, and the flags of the last good copy in
    /// `file`, for a start with no network. `cfg` must not move after
    /// this call: `id` points into `id_buf`.
    fn init(cfg: *TabletConfig) void {
        var un: linux.utsname = undefined;
        if (linux.errno(linux.uname(&un)) != .SUCCESS) return;
        const id = flags.idFromName(std.mem.sliceTo(&un.nodename, 0)) orelse return;
        @memcpy(&cfg.id_buf, id);
        cfg.id = &cfg.id_buf;
        var b: [flags.max_json]u8 = undefined;
        if (readSmall(cfg.file, &b)) |json| if (flags.parse(json, cfg.id)) |f| {
            cfg.flags = f;
            std.debug.print("house-panel: flags from {s}\n", .{cfg.file});
        };
    }

    /// Read the flags from the server when the time has come. A failed read
    /// keeps the flags that the panel has.
    fn refresh(cfg: *TabletConfig, client: *std.http.Client, src: *const Source, now: i64) void {
        if (cfg.id.len == 0 or now < cfg.next_s) return;
        const b = src.base orelse return;
        cfg.next_s = now + flags_retry_s;
        var ub: [320]u8 = undefined;
        const u = std.fmt.bufPrint(&ub, "{s}/api/house/netthings/config?id={s}", .{ b, cfg.id }) catch return;
        var body: [flags.max_json]u8 = undefined;
        var w: std.Io.Writer = .fixed(&body);
        refreshTlsTime(client);
        heart.step("fetch-flags");
        const res = netcall.fetch(client, .{ .location = .{ .url = u }, .response_writer = &w }) catch |err| {
            std.debug.print("house-panel: flags: {s}\n", .{@errorName(err)});
            return;
        };
        if (res.status != .ok) {
            std.debug.print("house-panel: flags: HTTP {d}\n", .{@backingInt(res.status)});
            return;
        }
        const json = w.buffered();
        const f = flags.parse(json, cfg.id) orelse {
            std.debug.print("house-panel: flags: not a config of {s}\n", .{cfg.id});
            return;
        };
        cfg.flags = f;
        cfg.next_s = now + flags_every_s;
        // Write /cfg (NAND) only when the copy changes.
        var old: [flags.max_json]u8 = undefined;
        const kept = readSmall(cfg.file, &old) orelse "";
        if (!std.mem.eql(u8, kept, std.mem.trim(u8, json, " \n\r\t\""))) {
            if (writeAtomic(cfg.file, json)) std.debug.print("house-panel: flags: new copy in {s}\n", .{cfg.file});
        }
    }

    /// The tablet id for the view, when the flag show-id is on.
    fn shownId(cfg: *const TabletConfig) []const u8 {
        return if (cfg.flags.show_id) cfg.id else "";
    }
};

/// Made-up networks for the --png screens.
fn demoSetup(which: []const u8, scroll: i32) setup.Setup {
    var su: setup.Setup = .{};
    const names = [_][]const u8{ "example-net", "BT-7XK2PQ", "VM8812345", "SKYQ9F3A", "TALKTALK-55E1A0", "Pretty Fly for a WiFi", "guest", "EE-Hub-a4f2", "BTWi-fi", "Virgin Media", "The LAN Before Time", "NETGEAR42", "Bill Wi the Science Fi", "PLUSNET-T7QK", "Starbucks", "DIRECT-6B-HP OfficeJet", "Hide Yo Kids Hide Yo WiFi", "vodafone-8C21", "Shell-FreeWiFi", "network-2", "Ring-0b77", "Sonos_Q4wd", "linksys", "garage", "TP-Link_2F06" };
    var text: [8192]u8 = undefined;
    var w: std.Io.Writer = .fixed(&text);
    for (names, 0..) |n, k| {
        const open = k == 8 or k == 14 or k == 18;
        w.print("BSS 00:00:00:00:00:{x:0>2}(on wlan0)\n\tsignal: -{d}.00 dBm\n\tSSID: {s}\n{s}", .{ k, 38 + k * 2 + (k % 3) * 3, n, if (open) "" else "\tRSN:\t * Version: 1\n" }) catch break;
    }
    su.setScan(w.buffered());
    su.setCurrent("example-net", "10.9.8.154");
    su.scrollTo(scroll);
    if (std.mem.eql(u8, which, "list")) return su;
    // The forget screens (REQ-HOUSE-024).
    if (std.mem.eql(u8, which, "list-away")) {
        su.setCurrent("Grandmas House", "");
        su.scrollTo(scroll);
        return su;
    }
    if (std.mem.eql(u8, which, "forget")) {
        su.screen = .forget;
        return su;
    }
    if (std.mem.eql(u8, which, "forgetting")) {
        su.screen = .forgetting;
        return su;
    }
    if (std.mem.eql(u8, which, "forget-fail")) {
        su.setForgotten(false, "Cannot remove the saved network from /cfg.");
        return su;
    }
    if (std.mem.eql(u8, which, "forgotten")) {
        su.setForgotten(true, "");
        return su;
    }
    // The entry screens: "BT-7XK2PQ" with a part of a password typed.
    @memcpy(su.ssid[0..9], "BT-7XK2PQ");
    su.ssid_len = 9;
    @memcpy(su.psk[0..10], "correcthor");
    su.psk_len = 10;
    su.screen = .entry;
    if (std.mem.eql(u8, which, "other")) {
        su.hidden = true;
        @memcpy(su.ssid[0..8], "attic ap");
        su.ssid_len = 8;
        su.psk_len = 0;
        su.field = .ssid;
    } else if (std.mem.eql(u8, which, "connecting")) {
        su.screen = .connecting;
    } else if (std.mem.eql(u8, which, "ok")) {
        su.setResult(true, "Address 10.9.8.154");
    } else if (std.mem.eql(u8, which, "fail")) {
        su.setResult(false, "The password may be wrong.");
    }
    return su;
}

/// The heartbeat for the panel watchdog (heartbeat.zig, REQ-HOUSE-057).
/// Only runPanel sets `path`: the other modes write no heartbeat.
const Heart = struct {
    path: ?[:0]const u8 = null,
    beat: heartbeat.Beat = .{ .pid = 0 },

    /// The main loop calls it on each pass, with the screen on show.
    fn tick(h: *Heart, screen: []const u8) void {
        if (h.path == null or !h.beat.tick(nowMs())) return;
        h.write(screen);
    }

    /// Write the step now, with the same counter: before a call that can
    /// wait, so that the watchdog log tells which call stopped the panel.
    fn step(h: *Heart, name: []const u8) void {
        if (h.path != null) h.write(name);
    }

    fn write(h: *Heart, name: []const u8) void {
        const p = h.path orelse return;
        var b: [64]u8 = undefined;
        const ln = h.beat.line(&b, name);
        // A temp file and a rename: the watchdog never reads half a line.
        var tb: [128]u8 = undefined;
        const tmp = std.fmt.bufPrintSentinel(&tb, "{s}.tmp", .{p}, 0) catch return;
        if (writeSmall(tmp, ln)) _ = linux.rename(tmp, p);
    }
};
var heart: Heart = .{};

fn nowMs() i64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &ts);
    return @as(i64, @intCast(ts.sec)) * 1000 + @divTrunc(@as(i64, @intCast(ts.nsec)), 1_000_000);
}

fn nowNs() i64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &ts);
    return @as(i64, @intCast(ts.sec)) * 1_000_000_000 + @as(i64, @intCast(ts.nsec));
}

fn nowS() i64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &ts);
    return @intCast(ts.sec);
}

fn sleepMs(ms: u64) void {
    const t: linux.timespec = .{ .sec = @intCast(ms / 1000), .nsec = @intCast((ms % 1000) * 1_000_000) };
    _ = linux.nanosleep(&t, null);
}

// ---- framebuffer ------------------------------------------------------------

const VarInfo = extern struct {
    xres: u32,
    yres: u32,
    xres_virtual: u32,
    yres_virtual: u32,
    xoffset: u32,
    yoffset: u32,
    bits_per_pixel: u32,
    rest: [33]u32,
};

const FixInfo = extern struct {
    id: [16]u8,
    smem_start: c_ulong,
    smem_len: u32,
    type: u32,
    type_aux: u32,
    visual: u32,
    xpanstep: u16,
    ypanstep: u16,
    ywrapstep: u16,
    line_length: u32,
    mmio_start: c_ulong,
    mmio_len: u32,
    accel: u32,
    capabilities: u16,
    reserved: [2]u16,
};

const Fb = struct {
    mem: []u32,
    width: i32,
    height: i32,
    stride: i32,
};

fn openFb(path: [:0]const u8) !Fb {
    const rc = linux.open(path, .{ .ACCMODE = .RDWR, .CLOEXEC = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return error.OpenFb;
    const fd: i32 = @intCast(rc);
    var vi: VarInfo = undefined;
    var fi: FixInfo = undefined;
    if (linux.errno(linux.ioctl(fd, 0x4600, @intFromPtr(&vi))) != .SUCCESS) return error.FbVar;
    if (linux.errno(linux.ioctl(fd, 0x4602, @intFromPtr(&fi))) != .SUCCESS) return error.FbFix;
    if (vi.bits_per_pixel != 32) return error.FbDepth;
    const size = @as(usize, fi.line_length) * vi.yres;
    const addr = linux.mmap(null, size, .{ .READ = true, .WRITE = true }, .{ .TYPE = .SHARED }, fd, 0);
    if (linux.errno(addr) != .SUCCESS) return error.FbMap;
    const ptr: [*]u32 = @ptrFromInt(addr);
    return .{ .mem = ptr[0 .. size / 4], .width = @intCast(vi.xres), .height = @intCast(vi.yres), .stride = @intCast(fi.line_length / 4) };
}

// ---- touch --------------------------------------------------------------------

const InputEvent = extern struct { sec: c_long, usec: c_long, type: u16, code: u16, value: i32 };
const AbsInfo = extern struct { value: i32, minimum: i32, maximum: i32, fuzz: i32, flat: i32, resolution: i32 };

const Pointer = struct {
    fd: i32,
    min: [2]i32 = .{ 0, 0 },
    max: [2]i32 = .{ 0, 0 },
    pos: [2]i32 = .{ 0, 0 },
    /// The finger is on the screen (BTN_TOUCH), now and at the last report.
    btn: bool = false,
    was: bool = false,
    /// Multi-touch (protocol B): one slot for each finger. The silead
    /// driver (gsl1680) gives up to 5. `id` is -1 when the slot is empty.
    slot: usize = 0,
    slots: [pong.max_contacts]Slot = @splat(.{}),
    /// The device sent ABS_MT_TRACKING_ID: the slots are good.
    mt: bool = false,
    /// With no multi-touch: a new id for each press.
    press_id: i32 = 0,
};

const Slot = struct { id: i32 = -1, pos: [2]i32 = .{ 0, 0 } };

/// A finger went down since the main loop last looked (REQ-HOUSE-039).
var touched = false;

/// What one read of a pointer saw, in screen pixels. A quick tap can give
/// a down and an up in the same read: the down comes first.
const Touch = struct { down: ?[2]i32 = null, move: ?[2]i32 = null, up: ?[2]i32 = null };

fn openPointers(out: []Pointer) usize {
    var n: usize = 0;
    var path_buf: [32]u8 = undefined;
    for (0..16) |k| {
        if (n == out.len) break;
        const path = std.fmt.bufPrintSentinel(&path_buf, "/dev/input/event{d}", .{k}, 0) catch continue;
        const rc = linux.open(path, .{ .ACCMODE = .RDONLY, .NONBLOCK = true, .CLOEXEC = true }, 0);
        if (linux.errno(rc) != .SUCCESS) continue;
        const fd: i32 = @intCast(rc);
        var p: Pointer = .{ .fd = fd };
        var ok = true;
        // EVIOCGABS(ABS_X) and EVIOCGABS(ABS_Y).
        for (0..2) |ax| {
            var ai: AbsInfo = undefined;
            if (linux.errno(linux.ioctl(fd, 0x80184540 + @as(u32, @intCast(ax)), @intFromPtr(&ai))) != .SUCCESS or ai.maximum <= ai.minimum) {
                ok = false;
                break;
            }
            p.min[ax] = ai.minimum;
            p.max[ax] = ai.maximum;
        }
        if (!ok) {
            _ = linux.close(fd);
            continue;
        }
        out[n] = p;
        n += 1;
    }
    return n;
}

/// Read the pending events. A report (SYN_REPORT) gives a down, a move or
/// an up, from the BTN_TOUCH (or BTN_LEFT) state before and after it.
fn pollTouch(p: *Pointer, w: i32, h: i32) Touch {
    var t: Touch = .{};
    var ev: [16]InputEvent = undefined;
    while (true) {
        const rc = linux.read(p.fd, @ptrCast(&ev), @sizeOf(@TypeOf(ev)));
        if (linux.errno(rc) != .SUCCESS or rc == 0) break;
        for (ev[0 .. rc / @sizeOf(InputEvent)]) |e| {
            if (e.type == 3 and (e.code == 0 or e.code == 0x35)) p.pos[0] = e.value;
            if (e.type == 3 and (e.code == 1 or e.code == 0x36)) p.pos[1] = e.value;
            if (e.type == 1 and (e.code == 0x14a or e.code == 0x110)) p.btn = e.value != 0;
            // ABS_MT_SLOT, ABS_MT_TRACKING_ID and the position of the slot.
            if (e.type == 3 and e.code == 0x2f) p.slot = @intCast(std.math.clamp(e.value, 0, pong.max_contacts));
            if (e.type == 3 and p.slot < pong.max_contacts) switch (e.code) {
                0x39 => {
                    p.slots[p.slot].id = e.value;
                    p.mt = true;
                },
                0x35 => p.slots[p.slot].pos[0] = e.value,
                0x36 => p.slots[p.slot].pos[1] = e.value,
                else => {},
            };
            if (e.type == 0 and e.code == 0) {
                const at: [2]i32 = .{
                    @divTrunc((p.pos[0] - p.min[0]) * w, p.max[0] - p.min[0] + 1),
                    @divTrunc((p.pos[1] - p.min[1]) * h, p.max[1] - p.min[1] + 1),
                };
                if (p.btn and !p.was) {
                    p.press_id +%= 1;
                    t.down = at;
                    touched = true;
                } else if (!p.btn and p.was) {
                    t.up = at;
                } else if (p.btn) t.move = at;
                p.was = p.btn;
            }
        }
    }
    return t;
}

/// The fingers on the screen now, in screen pixels. Without multi-touch,
/// the one pointer.
fn contacts(p: *const Pointer, w: i32, h: i32, out: []pong.Contact) usize {
    var n: usize = 0;
    if (!p.mt) {
        if (!p.btn or out.len == 0) return 0;
        out[0] = .{ .id = p.press_id, .x = scale(p, 0, p.pos[0], w), .y = scale(p, 1, p.pos[1], h) };
        return 1;
    }
    for (p.slots, 0..) |sl, k| {
        if (sl.id < 0 or n == out.len) continue;
        // The slot number keeps the ids of two pointers apart.
        out[n] = .{ .id = sl.id * 8 + @as(i32, @intCast(k)), .x = scale(p, 0, sl.pos[0], w), .y = scale(p, 1, sl.pos[1], h) };
        n += 1;
    }
    return n;
}

fn scale(p: *const Pointer, ax: usize, v: i32, size: i32) i32 {
    return @divTrunc((v - p.min[ax]) * size, p.max[ax] - p.min[ax] + 1);
}

// ---- Wi-Fi setup: the processes and files -----------------------------------------

/// Run `sh -c cmd` in the background. The main loop reaps it.
fn spawnSh(cmd: [:0]const u8) void {
    const pid = linux.fork();
    if (linux.errno(pid) != .SUCCESS) return;
    if (pid == 0) {
        const argv = [_:null]?[*:0]const u8{ "sh", "-c", cmd.ptr };
        const envp = [_:null]?[*:0]const u8{"PATH=/bin:/sbin:/usr/bin:/usr/sbin"};
        _ = linux.execve("/bin/sh", &argv, &envp);
        linux.exit(127);
    }
}

fn reapChildren() void {
    var status: i32 = 0;
    while (true) {
        const rc = linux.waitpid(-1, &status, linux.W.NOHANG);
        if (linux.errno(rc) != .SUCCESS or rc == 0) break;
    }
}

/// A small file, trimmed; null when it does not exist.
fn readSmall(path: [*:0]const u8, buf: []u8) ?[]const u8 {
    const rc = linux.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return null;
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    const n = linux.read(fd, buf.ptr, buf.len);
    if (linux.errno(n) != .SUCCESS) return null;
    return std.mem.trim(u8, buf[0..n], " \n\r\t\"");
}

fn writeSmall(path: [*:0]const u8, data: []const u8) bool {
    const rc = linux.open(path, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .CLOEXEC = true }, 0o600);
    if (linux.errno(rc) != .SUCCESS) return false;
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    return linux.errno(linux.write(fd, data.ptr, data.len)) == .SUCCESS;
}

const scan_file = "/tmp/wifi-scan.txt";
const result_file = "/tmp/wifi-apply.result";
const forget_file = "/tmp/wifi-forget.result";

fn startScan(su: *setup.Setup) void {
    su.scanning = true;
    _ = linux.unlink(scan_file);
    spawnSh("ip link set wlan0 up 2>/dev/null; iw dev wlan0 scan > /tmp/wifi-scan.tmp 2>&1; mv /tmp/wifi-scan.tmp " ++ scan_file);
}

/// Open the setup screens, with the network now in use and a new scan.
fn openSetup() setup.Setup {
    var su: setup.Setup = .{};
    var b1: [64]u8 = undefined;
    var b2: [32]u8 = undefined;
    su.setCurrent(readSmall("/tmp/wifi-ssid", &b1) orelse "", readSmall("/tmp/wifi-ip", &b2) orelse "");
    startScan(&su);
    return su;
}

// ---- sensors: the store, the receiver, the visits ------------------------------

fn wallS() i64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.REALTIME, &ts);
    return @intCast(ts.sec);
}

/// The home network, from the wpa_supplicant file of the tablet.
fn readHome() ?sensors.Home {
    var b: [2048]u8 = undefined;
    const conf = readSmall("/etc/wpa.conf", &b) orelse return null;
    return sensors.homeFromConf(conf);
}

// ---- the developer import (REQ-HOUSE-047) ------------------------------------

/// The running panel takes this file, adds it to the history, and writes
/// import_result. /tmp is RAM: no flash write for the hand-over.
const import_req = "/tmp/sensor-import.json";
const import_result = "/tmp/sensor-import.result";
const import_max = 8 << 20;

/// `--import-history FILE`: check the JSON, give it to the running panel,
/// and wait at most 20 s for its answer. A panel that does not run takes
/// the file when it starts (before a restart: /tmp is RAM).
fn importHistory(file: [:0]const u8, sensors_file: [:0]const u8) !void {
    const buf = try std.heap.page_allocator.alloc(u8, import_max + 1);
    defer std.heap.page_allocator.free(buf);
    const json = readRaw(file, buf) orelse {
        std.debug.print("house-panel: cannot read {s}\n", .{file});
        std.process.exit(1);
    };
    if (json.len > import_max) {
        std.debug.print("house-panel: {s} is larger than 8 MB\n", .{file});
        std.process.exit(1);
    }
    // Check the file before the panel gets it, with a copy of the paired
    // sensors.
    var check: sensors.Store = .{};
    var sb: [8192]u8 = undefined;
    if (readSmall(sensors_file, &sb)) |sj| check.load(sj);
    const r = check.importJson(std.heap.page_allocator, json, wallS()) catch |e| {
        std.debug.print("house-panel: {s} is not a correct import file: {s}\n", .{ file, @errorName(e) });
        std.process.exit(1);
    };
    logUnmatched(&r);
    std.debug.print("house-panel: {d} series, {d} points in the last 366 days for the paired sensors\n", .{ r.series, r.points });
    if (r.series == 0) {
        std.debug.print("house-panel: no series is for a paired sensor. Nothing to import.\n", .{});
        std.process.exit(1);
    }
    _ = linux.unlink(import_result);
    if (!writeAtomic(import_req, json)) std.process.exit(1);
    var k: usize = 0;
    while (k < 40) : (k += 1) {
        sleepMs(500);
        var rb: [256]u8 = undefined;
        if (readSmall(import_result, &rb)) |ans| {
            std.debug.print("house-panel: the panel says: {s}\n", .{ans});
            _ = linux.unlink(import_result);
            return;
        }
    }
    std.debug.print("house-panel: no answer from the panel in 20 s. The panel takes " ++ import_req ++ " when it starts.\n", .{});
}

/// One log line for each series with no paired sensor.
fn logUnmatched(r: *const sensors.ImportResult) void {
    for (r.unmatched[0..r.n_unmatched]) |*u| {
        std.debug.print("house-panel: import: no paired sensor has the label \"{s}\": skipped\n", .{u.get()});
    }
}

const max_cards = sensors.max_cards;

/// The tablet's own sensors (REQ-HOUSE-034 to REQ-HOUSE-038).
const Hub = struct {
    store: sensors.Store = .{},
    cards: sensors.Cards = .{},
    flush: sensors.Flush = .{},
    file: [:0]const u8,
    hist_file: [:0]const u8,
    /// One year of hourly buckets (REQ-HOUSE-054), in RAM and in this file.
    year_file: [:0]const u8,
    year: *sensors.Year,
    /// A full write of the year file that runs on its own thread.
    rewrite: ?*durable.Rewrite = null,
    /// The receiver: a TCP socket on sensors.port, or -1.
    listen_fd: i32 = -1,
    /// The time zone of the last server data, for a clock with no server.
    tz_offset_min: i32 = 0,

    /// A visit (`sensor-net send`) to sensor `visit` runs.
    visit: ?usize = null,
    visit_ms: i64 = 0,
    visit_ip: sensors.Ip = .{},
    visit_ap: bool = false,
    next_visit_ms: i64 = 0,
    /// A reading from a sensor that is not in the store, while "Add
    /// sensor" scans: main.zig gives it to the pairing (REQ-HOUSE-048).
    stranger: ?struct { rep: sensors.Report, ip: sensors.Ip } = null,
    /// A removed sensor sent a reading: turn its setup network on again,
    /// at this address (REQ-HOUSE-048).
    reopen: ?sensors.Ip = null,
    /// A reading came from this sensor: it is awake now.
    awake: [sensors.max_sensors]bool = @splat(false),
    tablet_ip: sensors.Ip = .{},
    next_ip_ms: i64 = 0,
    /// The developer import: the next check, and a new import to show.
    next_import_ms: i64 = 0,
    imported: bool = false,
    /// One more at each change of the store (a reading, a pairing, a
    /// rename, a remove, an import, a delete): the web page gets a new
    /// copy (sensors.Share).
    rev: u32 = 0,

    const send_req = "/tmp/sensor-send.req";
    const send_result = "/tmp/sensor-send.result";
    /// A visit to a sensor with an old tablet address, this often.
    const visit_every_ms: i64 = 20 * 1000;
    const visit_limit_ms: i64 = 60 * 1000;
    /// `visit` of the request to a removed sensor (rpcReopen).
    const reopen_visit = std.math.maxInt(usize);

    fn init(h: *Hub) void {
        var b: [8192]u8 = undefined;
        if (readSmall(h.file, &b)) |json| h.store.load(json);
        if (h.store.n > 0) {
            const hb = std.heap.page_allocator.alloc(u8, sensors.Store.hist_size) catch return h.listen();
            defer std.heap.page_allocator.free(hb);
            if (readRaw(h.hist_file, hb)) |data| h.store.loadHistory(data);
            std.debug.print("house-panel: {d} sensor(s) from {s}\n", .{ h.store.n, h.file });
            h.loadYear();
        }
        h.store.year = h.year;
        h.listen();
    }

    /// Listen on sensors.port. The image has no firewall, and nothing
    /// else uses the port (REQ-HOUSE-036).
    fn listen(h: *Hub) void {
        const rc = linux.socket(linux.AF.INET, linux.SOCK.STREAM | linux.SOCK.NONBLOCK | linux.SOCK.CLOEXEC, 0);
        if (linux.errno(rc) != .SUCCESS) return;
        const fd: i32 = @intCast(rc);
        const one: u32 = 1;
        _ = linux.setsockopt(fd, linux.SOL.SOCKET, linux.SO.REUSEADDR, @ptrCast(&one), 4);
        const addr: linux.sockaddr.in = .{ .port = std.mem.nativeToBig(u16, sensors.port), .addr = 0 };
        if (linux.errno(linux.bind(fd, @ptrCast(&addr), @sizeOf(linux.sockaddr.in))) != .SUCCESS or
            linux.errno(linux.listen(fd, 8)) != .SUCCESS)
        {
            std.debug.print("house-panel: sensors: cannot listen on port {d}\n", .{sensors.port});
            _ = linux.close(fd);
            return;
        }
        h.listen_fd = fd;
        std.debug.print("house-panel: sensors: listening on port {d}\n", .{sensors.port});
    }

    /// Take the readings that wait. True when one of them is new.
    /// `scanning`: "Add sensor" scans, so an unknown sensor goes to
    /// `stranger`.
    fn poll(h: *Hub, now_s: i64, scanning: bool) bool {
        if (h.listen_fd < 0) return false;
        var got = false;
        var k: usize = 0;
        while (k < 4) : (k += 1) {
            var peer: linux.sockaddr.in = undefined;
            var len: linux.socklen_t = @sizeOf(linux.sockaddr.in);
            const rc = linux.accept4(h.listen_fd, @ptrCast(&peer), &len, linux.SOCK.CLOEXEC);
            if (linux.errno(rc) != .SUCCESS) break;
            const fd: i32 = @intCast(rc);
            defer _ = linux.close(fd);
            // The sensor sends the request at once. Wait at most 0.5 s.
            const tv: linux.timeval = .{ .sec = 0, .usec = 500_000 };
            _ = linux.setsockopt(fd, linux.SOL.SOCKET, linux.SO.RCVTIMEO, @ptrCast(&tv), @sizeOf(linux.timeval));
            var buf: [2048]u8 = undefined;
            var n: usize = 0;
            while (n < buf.len) {
                const r = linux.read(fd, buf[n..].ptr, buf.len - n);
                if (linux.errno(r) != .SUCCESS or r == 0) break;
                n += r;
                if (std.mem.indexOf(u8, buf[0..n], "\r\n\r\n") != null) break;
            }
            const a: [4]u8 = @bitCast(peer.addr);
            var ipb: [16]u8 = undefined;
            const ip = std.fmt.bufPrint(&ipb, "{d}.{d}.{d}.{d}", .{ a[0], a[1], a[2], a[3] }) catch "";
            const rep = sensors.parseRequest(buf[0..n]);
            const i: ?usize = if (rep) |r| h.store.find(r.id) else null;
            const ans = sensors.response(i != null);
            _ = linux.write(fd, ans.ptr, ans.len);
            const idx = i orelse {
                // The adopt path wins over the remove path (REQ-HOUSE-048).
                if (rep) |r| {
                    if (scanning) {
                        h.stranger = .{ .rep = r, .ip = .{} };
                        h.stranger.?.ip.set(ip);
                        continue;
                    }
                    if (h.reopen == null and h.store.takeGone(r.id, nowMs()) != null) {
                        std.debug.print("house-panel: sensors: reading of a removed sensor from {s}: its setup network goes on again\n", .{ip});
                        h.reopen = .{};
                        h.reopen.?.set(ip);
                        continue;
                    }
                }
                std.debug.print("house-panel: sensors: not a reading of this tablet from {s}\n", .{ip});
                continue;
            };
            // The readings stay on the tablet (REQ-HOUSE-035): the log
            // has the name, not the values.
            h.store.record(idx, rep.?.reading, now_s, ip);
            h.rev +%= 1;
            h.flush.dirty = true;
            h.awake[idx] = true;
            got = true;
            std.debug.print("house-panel: sensors: reading of {s}\n", .{h.store.items[idx].name.get()});
        }
        return got;
    }

    /// The store changed (a pairing, a rename, a remove): write it now.
    /// The history of a removed sensor goes at the next history write.
    fn storeChanged(h: *Hub) void {
        h.rev +%= 1;
        var b: [4096]u8 = undefined;
        var w: std.Io.Writer = .fixed(&b);
        h.store.save(&w) catch return;
        if (writeAtomic(h.file, w.buffered())) std.debug.print("house-panel: sensors: saved {d}\n", .{h.store.n});
        h.flush.dirty = true;
    }

    /// Read the year file (REQ-HOUSE-054). No file: an empty year (an
    /// upgrade from a tablet with only the 48 h file). A bad file or a bad
    /// record never stops the panel: the load skips it.
    fn loadYear(h: *Hub) void {
        const size = fileSize(h.year_file) orelse return;
        const rc = linux.open(h.year_file.ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
        if (linux.errno(rc) != .SUCCESS) return;
        const fd: i32 = @intCast(rc);
        defer _ = linux.close(fd);
        // A file that is too large (no compaction for a long time): read
        // its end, the newest hours.
        const n: usize = @intCast(@min(size, year_read_max));
        const buf = std.heap.page_allocator.alloc(u8, n) catch return;
        defer std.heap.page_allocator.free(buf);
        var got: usize = 0;
        while (got < n) {
            const r = linux.pread(fd, buf[got..].ptr, n - got, @intCast(size - n + got));
            if (linux.errno(r) != .SUCCESS or r == 0) break;
            got += r;
        }
        h.year.load(buf[0..got], h.store.list());
        if (n < size) h.year.untidy = true;
        std.debug.print("house-panel: sensors: {d} KB of hours from {s}{s}\n", .{ got / 1024, h.year_file, if (h.year.untidy) " (it has bad records: they are skipped)" else "" });
    }

    /// The year file (REQ-HOUSE-054): a full write when it is due, on its
    /// own thread (durable.zig), then the records of the hours that ended,
    /// in one append. While the full write runs, no append: the rename
    /// would lose it. The hours stay in RAM, and the next append adds them.
    fn tickYear(h: *Hub, now_s: i64) void {
        if (h.rewrite) |rw| {
            const ok = rw.poll() orelse return;
            h.rewrite = null;
            if (ok) {
                std.debug.print("house-panel: sensors: wrote {s}\n", .{h.year_file});
            } else {
                std.debug.print("house-panel: cannot write {s}\n", .{h.year_file});
                // Try again at the next compaction, not at each loop.
                h.year.untidy = true;
                h.year.last_compact_s = now_s;
            }
        }
        if (h.year.rewriteDue(now_s)) {
            h.rewrite = durable.Rewrite.start(h.year, h.year_file);
            // The flags go now: a Remove during the write sets them
            // again, and gets its own write.
            h.year.wrote(now_s);
            if (h.rewrite != null) return;
            h.year.untidy = true;
        }
        var buf: [sensors.Year.append_max]u8 = undefined;
        var w: std.Io.Writer = .fixed(&buf);
        const recs = h.year.closeHours(&h.store, now_s, &w) catch return;
        if (recs == 0) return;
        if (!appendYear(h.year_file, w.buffered())) {
            std.debug.print("house-panel: cannot add to {s}\n", .{h.year_file});
            // The hours stay in RAM: the next full write has them.
            h.year.untidy = true;
        }
    }

    /// Write the history to /cfg now.
    fn saveHistory(h: *Hub, now_s: i64) void {
        h.flush.done(now_s);
        const hb = std.heap.page_allocator.alloc(u8, sensors.Store.hist_size) catch return;
        defer std.heap.page_allocator.free(hb);
        var w: std.Io.Writer = .fixed(hb);
        h.store.saveHistory(&w) catch return;
        _ = writeAtomic(h.hist_file, w.buffered());
    }

    /// A developer import waits in /tmp (REQ-HOUSE-047): add it, write
    /// the store and the history, and answer. True when the store changed.
    fn checkImport(h: *Hub, now_s: i64) bool {
        const st = linux.access(import_req, linux.F_OK);
        if (linux.errno(st) != .SUCCESS) return false;
        const buf = std.heap.page_allocator.alloc(u8, import_max + 1) catch return false;
        defer std.heap.page_allocator.free(buf);
        const json = readRaw(import_req, buf) orelse return false;
        _ = linux.unlink(import_req);
        var ab: [160]u8 = undefined;
        const ans = if (h.store.importJson(std.heap.page_allocator, json, now_s)) |r| blk: {
            logUnmatched(&r);
            break :blk std.fmt.bufPrint(&ab, "ok: {d} series, {d} points added ({d} series and {d} points skipped)", .{ r.series, r.points, r.skipped_series, r.skipped_points }) catch "ok";
        } else |e| std.fmt.bufPrint(&ab, "fail: {s}", .{@errorName(e)}) catch "fail";
        std.debug.print("house-panel: sensors: import: {s}\n", .{ans});
        _ = writeSmall(import_result, ans);
        h.storeChanged();
        h.saveHistory(now_s);
        return true;
    }

    /// The writes of the history, and the visits to the sensors.
    fn tick(h: *Hub, now_ms: i64, now_s: i64, off_home: bool) void {
        if (h.flush.due(now_s)) h.saveHistory(now_s);
        if (h.store.n > 0 or h.year.must_rewrite) h.tickYear(now_s);
        if (now_ms >= h.next_import_ms) {
            h.next_import_ms = now_ms + 2000;
            if (h.checkImport(now_s)) h.imported = true;
        }
        if (now_ms >= h.next_ip_ms) {
            h.next_ip_ms = now_ms + 5000;
            var ib: [32]u8 = undefined;
            h.tablet_ip.set(readSmall("/tmp/wifi-ip", &ib) orelse "");
        }
        if (off_home) return;
        h.checkVisit(now_ms);
        if (h.visit == null) h.startReopen(now_ms);
        if (h.visit == null) h.startVisit(now_ms);
    }

    /// The end of a visit: the sensor has the tablet's address now, and
    /// its setup network is off.
    fn checkVisit(h: *Hub, now_ms: i64) void {
        const i = h.visit orelse return;
        var rb: [64]u8 = undefined;
        const r = readSmall(send_result, &rb) orelse {
            if (now_ms - h.visit_ms > visit_limit_ms) h.visit = null;
            return;
        };
        _ = linux.unlink(send_result);
        h.visit = null;
        std.debug.print("house-panel: sensors: visit: {s}\n", .{r});
        if (!std.mem.eql(u8, r, "ok") or i >= h.store.n) return;
        const x = &h.store.items[i];
        x.hook_ip.set(h.visit_ip.get());
        if (h.visit_ap) x.ap_off = true;
        h.storeChanged();
    }

    /// Turn the setup network of a removed sensor on again, while it is
    /// awake after its reading (REQ-HOUSE-048).
    fn startReopen(h: *Hub, now_ms: i64) void {
        const ip = h.reopen orelse return;
        h.reopen = null;
        var b: [128]u8 = undefined;
        var w: std.Io.Writer = .fixed(&b);
        sensors.rpcReopen(&w) catch return;
        if (!writeSmall(send_req, w.buffered())) return;
        _ = linux.unlink(send_result);
        var cb: [128]u8 = undefined;
        const cmd = std.fmt.bufPrintSentinel(&cb, "/bin/sensor-net send {s} " ++ send_req, .{ip.get()}, 0) catch return;
        spawnSh(cmd);
        h.visit = reopen_visit;
        h.visit_ms = now_ms;
        std.debug.print("house-panel: sensors: visit a removed sensor at {s}\n", .{ip.get()});
    }

    /// Visit a sensor that needs it (sensors.needsRebind) when it is
    /// awake: at once after its reading. For an old tablet address, also
    /// each visit_every_ms: the sensor answers only while it is awake
    /// (REQ-HOUSE-036).
    fn startVisit(h: *Hub, now_ms: i64) void {
        const ip = h.tablet_ip.get();
        for (h.store.items[0..h.store.n], 0..) |*x, i| {
            const awake = h.awake[i];
            h.awake[i] = false;
            if (x.ip.len == 0 or !sensors.needsRebind(x, ip)) continue;
            const moved = !x.hook_ip.eql(ip);
            if (!awake and !(moved and now_ms >= h.next_visit_ms)) continue;
            var b: [2048]u8 = undefined;
            var w: std.Io.Writer = .fixed(&b);
            sensors.rpcRebind(&w, x, ip) catch continue;
            if (!writeSmall(send_req, w.buffered())) continue;
            _ = linux.unlink(send_result);
            var cb: [128]u8 = undefined;
            const cmd = std.fmt.bufPrintSentinel(&cb, "/bin/sensor-net send {s} " ++ send_req, .{x.ip.get()}, 0) catch continue;
            spawnSh(cmd);
            h.visit = i;
            h.visit_ms = now_ms;
            h.visit_ip.set(ip);
            h.visit_ap = !x.ap_off;
            h.next_visit_ms = now_ms + visit_every_ms;
            std.debug.print("house-panel: sensors: visit {s}\n", .{x.name.get()});
            return;
        }
    }

    /// The dashboard to show: the sensors as the first room cards. `d` is
    /// the server data, or null. With no sensors, `d`.
    /// `extra`: the Energy cards (REQ-HOUSE-049), after the sensors.
    fn withSensors(h: *Hub, d: ?*const model.Dashboard, out: *model.Dashboard, rooms: *[max_cards]model.Room, now_s: i64, extra: []const model.Room, range: u8) ?*const model.Dashboard {
        if (d) |x| h.tz_offset_min = x.tz_offset_min;
        // The sensor cards have the range switch of the Energy card
        // (REQ-HOUSE-055).
        return h.cards.mergeRange(&h.store, d, out, rooms, now_s, h.tz_offset_min, extra, range, true);
    }
};

/// A whole file into `buf` (binary, no trim); null when it does not exist.
fn readRaw(path: [*:0]const u8, buf: []u8) ?[]const u8 {
    const rc = linux.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return null;
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    var n: usize = 0;
    while (n < buf.len) {
        const r = linux.read(fd, buf[n..].ptr, buf.len - n);
        if (linux.errno(r) != .SUCCESS or r == 0) break;
        n += r;
    }
    return buf[0..n];
}

/// The network steps of "Add sensor" on the tablet: `iw` for the scan,
/// and `sensor-net setup` (utils/netthings/initramfs) for the rest.
const RealNet = struct {
    const scan_out = "/tmp/sensor-scan.txt";
    const setup_req = "/tmp/sensor-net.req";
    const setup_result = "/tmp/sensor-net.result";

    fn net(r: *RealNet) pairing.Net {
        return .{ .ptr = r, .vtable = &.{ .startScan = scan, .scanResult = scanResult, .startSetup = startSetup, .setupProgress = setupProgress } };
    }

    fn scan(_: *anyopaque) void {
        _ = linux.unlink(scan_out);
        spawnSh("iw dev wlan0 scan > /tmp/sensor-scan.tmp 2>&1; mv /tmp/sensor-scan.tmp " ++ scan_out);
    }

    fn scanResult(_: *anyopaque, buf: []u8) ?[]const u8 {
        const text = readSmall(scan_out, buf) orelse return null;
        _ = linux.unlink(scan_out);
        return text;
    }

    fn startSetup(_: *anyopaque, ssid: []const u8, requests: []const u8) bool {
        // The name is "ShellyHTG3-" and 12 hex digits (sensors.idFromSsid),
        // so it is safe in the shell command.
        if (sensors.idFromSsid(ssid) == null) return false;
        _ = linux.unlink(setup_result);
        if (!writeSmall(setup_req, requests)) return false;
        var cb: [128]u8 = undefined;
        const cmd = std.fmt.bufPrintSentinel(&cb, "/bin/sensor-net setup {s} " ++ setup_req, .{ssid}, 0) catch return false;
        spawnSh(cmd);
        std.debug.print("house-panel: sensor setup: {s}\n", .{ssid});
        return true;
    }

    fn setupProgress(_: *anyopaque, buf: []u8) []const u8 {
        return readSmall(setup_result, buf) orelse "";
    }
};

// ---- sensors: the --png screens -----------------------------------------------

/// Demo sensors for the --png screens: made-up names, and 48 h of
/// made-up reports (a change of 0.5 C or 5 %, or one each 2 hours).
fn demoStore(store: *sensors.Store, n: usize, now_s: i64) void {
    const names = [_][]const u8{ "Living room", "Bedroom", "Kitchen", "Bathroom", "Hall", "Study", "Loft" };
    store.* = .{};
    for (0..@min(n, sensors.max_sensors)) |k| {
        var ib: [12]u8 = undefined;
        _ = std.fmt.bufPrint(&ib, "{x:0>12}", .{k + 1}) catch unreachable;
        var nb: [24]u8 = undefined;
        const name = if (k < names.len) names[k] else std.fmt.bufPrint(&nb, "Sensor {d}", .{k + 1}) catch "x";
        const i = store.add(sensors.parseId(&ib).?, name, "10.9.8.154").?;
        store.items[i].ap_off = true;
        var t: i64 = now_s - 48 * 3600;
        var last_t: f32 = -100;
        var last_h: f32 = -100;
        var last_s: i64 = 0;
        const kf: f32 = @floatFromInt(k);
        while (t <= now_s - 300) : (t += 60) {
            const x: f32 = @as(f32, @floatFromInt(@mod(t, 86400))) / 86400.0 * 2 * std.math.pi;
            const kk = @mod(kf, 4);
            const temp = 19.5 + kk - 1.5 * kk * 0.5 + 2.2 * @sin(x - 1.9 + kf * 0.4);
            const hum = 52 - 6 * @sin(x - 1.2) + 3 * kk;
            if (@abs(temp - last_t) >= 0.5 or @abs(hum - last_h) >= 5 or t - last_s >= 2 * 3600) {
                store.record(i, .{ .t = @round(temp * 10) / 10, .h = @round(hum), .battery = @intCast(90 - k * 7) }, t, "10.9.8.60");
                last_t = temp;
                last_h = hum;
                last_s = t;
            }
        }
    }
}

/// A demo year for the --png screens (REQ-HOUSE-055): made-up hours for
/// the `days` days before now, up to the 48 h history of demoStore. The
/// days get warmer to the end, as in spring. With more than 6 days, 10
/// hours 5 days ago have no value, and with more than 21 days, all of the
/// day 20 days ago: they show as gaps.
fn demoYear(store: *sensors.Store, year: *sensors.Year, now_s: i64, days: i64) void {
    const yr = @import("sensor_year.zig");
    year.* = .{};
    store.year = year;
    const cur = @divFloor(now_s, 3600);
    // The UK day 20 days ago.
    const gap_day = energy.ukDayStart(energy.ukDayStart(now_s) - 20 * 86400 + 12 * 3600);
    for (store.items[0..store.n], 0..) |*x, k| {
        const kf: f64 = @floatFromInt(k);
        const kk = @mod(kf, 4);
        var hr = cur - days * 24;
        while (hr < cur - 48) : (hr += 1) {
            const back = cur - hr;
            if (days > 6 and back >= 5 * 24 and back < 5 * 24 + 10) continue;
            const t = hr * 3600;
            if (days > 21 and energy.ukDayStart(t) == gap_day) continue;
            const xd: f64 = @as(f64, @floatFromInt(@mod(t, 86400))) / 86400.0 * 2 * std.math.pi;
            const age: f64 = @as(f64, @floatFromInt(back)) / 24.0;
            // A slow change over the weeks, and a cold spell 12 days ago.
            const drift = -0.06 * age + 1.2 * @sin(age / 4.0 + kf) - (if (@abs(age - 12) < 2) @as(f64, 2.5) else 0);
            const temp = 19.5 + kk - 1.5 * kk * 0.5 + 2.2 * @sin(xd - 1.9 + kf * 0.4) + drift;
            const hum = 52 - 6 * @sin(xd - 1.2) + 3 * kk + 4 * @sin(age / 3.0);
            const v = struct {
                fn s(m: f64, d: f64) yr.Stat {
                    return .{ .mean = @intFromFloat(@round(m * 10)), .min = @intFromFloat(@round((m - d) * 10)), .max = @intFromFloat(@round((m + d) * 10)) };
                }
            }.s;
            year.put(x.id, hr, .{ .t = v(temp, 0.3), .h = v(hum, 1.5) });
        }
    }
}

/// Draw a --screen of the sensors. False when `which` is not one.
fn demoSensors(c: cv.Canvas, which: []const u8, version: []const u8) bool {
    const now_s: i64 = 1_796_000_000;
    const now_ms: i64 = 1000;
    const S = struct {
        var store: sensors.Store = .{};
        var cards: sensors.Cards = .{};
    };
    const store = &S.store;
    if (std.mem.startsWith(u8, which, "panel-sensors")) {
        // ":N" gives N sensors. ":N:G" shows group G of the cards. ":N:G:P"
        // shows metric P (1: humidity). ":N:G:P:R" shows range R (0: 48h,
        // 1: 7d, 2: 30d). Then "back" adds the bar of the return to 48h,
        // at 60 %, and "Kd" gives K days of data, not 40 (REQ-HOUSE-055).
        var it = std.mem.splitScalar(u8, which, ':');
        _ = it.next();
        const n = std.fmt.parseInt(usize, it.next() orelse "1", 10) catch 1;
        const g = std.fmt.parseInt(usize, it.next() orelse "0", 10) catch 0;
        const pg = std.fmt.parseInt(usize, it.next() orelse "0", 10) catch 0;
        const rg: u8 = @min(std.fmt.parseInt(u8, it.next() orelse "0", 10) catch 0, 2);
        var back = false;
        var days: i64 = 40;
        while (it.next()) |x| {
            if (std.mem.eql(u8, x, "back")) back = true;
            if (x.len > 1 and x[x.len - 1] == 'd') days = std.fmt.parseInt(i64, x[0 .. x.len - 1], 10) catch days;
        }
        demoStore(store, n, now_s);
        const year = std.heap.page_allocator.create(sensors.Year) catch return false;
        defer std.heap.page_allocator.destroy(year);
        demoYear(store, year, now_s, days);
        var d: model.Dashboard = .{ .now = now_s };
        d.rooms = S.cards.buildRange(store, now_s, now_s, d.history_hours, rg, true);
        view.draw(c, &d, .{ .local_s = now_s, .server_now = now_s, .version = version, .group = g, .page = .{ pg, pg, pg }, .range = rg, .range_left = if (back and rg > 0) 0.6 else null });
        return true;
    }
    if (std.mem.startsWith(u8, which, "sensor")) {
        var u = sensor_screen.Ui.open(0);
        const many = std.mem.eql(u8, which, "sensors-many");
        demoStore(store, if (std.mem.eql(u8, which, "sensors-empty")) 0 else if (many) 6 else 2, now_s);
        if (many) u.page = 1;
        if (std.mem.eql(u8, which, "sensor-rename")) {
            u.screen = .rename;
            u.sel = 1;
            u.entry = pairing.NameEntry.init("Bedroo");
        } else if (std.mem.eql(u8, which, "sensor-remove")) {
            u.screen = .remove;
            u.sel = 1;
        } else if (std.mem.eql(u8, which, "sensor-clear")) {
            u.screen = .clear;
        } else if (!std.mem.eql(u8, which, "sensors") and !std.mem.eql(u8, which, "sensors-empty") and !many) return false;
        sensor_screen.draw(&u, c, now_ms, now_s, store);
        return true;
    }
    if (!std.mem.startsWith(u8, which, "pair-")) return false;
    var home: sensors.Home = .{};
    home.ssid.set("example-net");
    home.pass.set("example-password");
    demoStore(store, 1, now_s);
    var p = pairing.Pairing.start(home, "10.9.8.154", 0);
    const ph = which["pair-".len..];
    if (std.mem.eql(u8, ph, "scanning")) {
        // The guide at its last frame.
    } else if (std.mem.eql(u8, ph, "not-found")) {
        p.status = .not_found;
    } else if (std.mem.eql(u8, ph, "connecting")) {
        p.phase = .connecting;
        p.setup_ms = 0;
        p.progress.joined = true;
    } else if (std.mem.eql(u8, ph, "name")) {
        p.phase = .naming;
        p.entry = pairing.NameEntry.init(store.defaultName());
    } else if (std.mem.eql(u8, ph, "waiting")) {
        p.phase = .waiting;
    } else if (std.mem.eql(u8, ph, "waiting-long")) {
        // No reading after 31 s.
        p.phase = .waiting;
        p.wait_ms = 2400 - 31_000;
    } else if (std.mem.eql(u8, ph, "done")) {
        p.phase = .done;
        p.index = 0;
    } else if (std.mem.eql(u8, ph, "failed")) {
        p.phase = .home_fail;
    } else if (std.mem.eql(u8, ph, "no-wifi")) {
        p.phase = .no_wifi;
    } else return false;
    pairing.draw(&p, c, if (p.phase == .scanning) sensor_guide.frameStart(sensor_guide.press_frame) + 100 else 2400, store);
    return true;
}

// ---- the Energy tile (REQ-HOUSE-049 to REQ-HOUSE-052) ---------------------------

/// The Energy and sensor cards go back to 48h after this long with no
/// touch (REQ-HOUSE-053, REQ-HOUSE-055).
const range_return_s: i64 = 5 * 60;

/// The worker of the Energy tile, on its own thread with its own HTTP
/// client: a slow answer from Bright never stops the drawing or the
/// touch (REQ-HOUSE-052).
const EnergyThread = struct {
    client: std.http.Client,
    ch: energy.ClientHttp = undefined,
    w: energy.Worker = undefined,
    file: [:0]const u8,

    /// Keep the account in `file`, mode 0600, or remove the file
    /// (REQ-HOUSE-051).
    fn save(ptr: *anyopaque, json: ?[]const u8) bool {
        const t: *EnergyThread = @ptrCast(@alignCast(ptr));
        const j = json orelse {
            const rc = linux.unlink(t.file);
            return linux.errno(rc) == .SUCCESS or linux.errno(rc) == .NOENT;
        };
        // writeSmall makes a new file with mode 0600. A temp file of an
        // earlier write can have another mode: remove it first.
        var tb: [256]u8 = undefined;
        const tmp = std.fmt.bufPrintSentinel(&tb, "{s}.tmp", .{t.file}, 0) catch return false;
        _ = linux.unlink(tmp);
        return writeAtomic(t.file, j);
    }

    fn run(t: *EnergyThread) void {
        while (true) {
            t.w.step(wallS());
            sleepMs(1000);
        }
    }
};

/// `--glow-login-test EMAIL PASSWORD`: only the login, with the client and
/// the code of the tablet. One line: "refused", "ok" or "error <name>".
/// It never prints the password or the token (REQ-HOUSE-051).
fn glowLoginTest(client: *std.http.Client, base: []const u8, email: []const u8, password: []const u8) void {
    const T = struct {
        fn save(_: *anyopaque, _: ?[]const u8) bool {
            return false;
        }
    };
    var link: energy.Link = .{};
    var share: energy.Share = .{};
    var ch: energy.ClientHttp = .{ .client = client };
    const w = std.heap.page_allocator.create(energy.Worker) catch return;
    defer std.heap.page_allocator.destroy(w);
    w.* = .{ .http = ch.http(), .base = base, .store = .{ .ptr = w, .save = T.save }, .link = &link, .share = &share };
    const ok = w.loginTest(email, password) catch |err| {
        std.debug.print("glow-login-test: error {s}\n", .{@errorName(err)});
        std.process.exit(1);
    };
    std.debug.print("glow-login-test: {s}\n", .{if (ok) "ok" else "refused"});
}

fn startEnergy(gpa: std.mem.Allocator, io: std.Io, file: [:0]const u8, base: []const u8, link: *energy.Link, share: *energy.Share) void {
    const t = gpa.create(EnergyThread) catch return;
    t.* = .{ .client = .{ .allocator = gpa, .io = io }, .file = file };
    t.ch = .{ .client = &t.client };
    t.w = .{ .http = t.ch.http(), .base = base, .store = .{ .ptr = t, .save = EnergyThread.save }, .link = link, .share = share };
    t.w.prng = .init(@bitCast(nowNs()));
    var b: [2048]u8 = undefined;
    defer std.crypto.secureZero(u8, &b);
    if (readRaw(file, &b)) |json| {
        t.w.load(json);
        if (t.w.has_cfg) std.debug.print("house-panel: energy: a Bright account from {s}\n", .{file});
    }
    const th = std.Thread.spawn(.{}, EnergyThread.run, .{t}) catch |err| {
        std.debug.print("house-panel: energy: thread: {s}\n", .{@errorName(err)});
        return;
    };
    th.detach();
}

/// Draw a --screen of Energy, or the panel with the demo Electricity
/// card. False when `which` is not one.
fn demoEnergy(c: cv.Canvas, which: []const u8, version: []const u8) bool {
    // 17:53 UTC (GMT), so that today has some half-hours.
    const now_s: i64 = 1_796_000_000 + 17 * 3600;
    const S = struct {
        var store: sensors.Store = .{};
        var cards: sensors.Cards = .{};
        var data: energy.Data = .{};
        var ecards: energy.Cards = .{};
        var rooms: [max_cards]model.Room = undefined;
    };
    if (std.mem.startsWith(u8, which, "panel-energy")) {
        // ":N" gives N sensors. ":N:G" shows group G of the cards.
        var it = std.mem.splitScalar(u8, which, ':');
        _ = it.next();
        const n = std.fmt.parseInt(usize, it.next() orelse "1", 10) catch 1;
        const g = std.fmt.parseInt(usize, it.next() orelse "0", 10) catch 0;
        // ":N:G:P": each card shows its metric P (1: the usage of the
        // Energy card, the humidity of a sensor card).
        const pg = std.fmt.parseInt(usize, it.next() orelse "0", 10) catch 0;
        // ":N:G:P:R": the range R of the Energy cards (0: 48h, 1: 7d,
        // 2: 30d). ":N:G:P:R:back": the bar of the return to 48h, at 60 %.
        const rg = std.fmt.parseInt(u8, it.next() orelse "0", 10) catch 0;
        const back = std.mem.eql(u8, it.next() orelse "", "back");
        demoStore(&S.store, n, now_s);
        const year = std.heap.page_allocator.create(sensors.Year) catch return false;
        defer std.heap.page_allocator.destroy(year);
        demoYear(&S.store, year, now_s, 40);
        energy.demoData(&S.data, now_s, false);
        const extra = S.ecards.buildRange(&S.data, now_s, now_s, energy.history_hours, @min(rg, 2), true);
        var out: model.Dashboard = undefined;
        const d = S.cards.mergeRange(&S.store, null, &out, &S.rooms, now_s, 0, extra, @min(rg, 2), true);
        view.draw(c, d, .{ .local_s = now_s, .server_now = now_s, .version = version, .group = g, .page = .{ pg, pg, pg }, .range = @min(rg, 2), .range_left = if (back and rg > 0) 0.6 else null });
        return true;
    }
    if (!std.mem.startsWith(u8, which, "energy-")) return false;
    const sc = which["energy-".len..];
    var v: energy.View = .{ .status = .ok };
    v.email.set("person@example.com");
    var u = energy_screen.Ui.open(0, .{});
    u.email.set("person@example.com");
    if (std.mem.eql(u8, sc, "none")) {
        // No account.
    } else if (std.mem.eql(u8, sc, "add")) {
        u.screen = .add;
        u.password.set("example-pas");
        u.field = .password;
    } else if (std.mem.eql(u8, sc, "checking")) {
        u.screen = .checking;
    } else if (std.mem.eql(u8, sc, "wrong")) {
        u.screen = .wrong;
    } else if (std.mem.eql(u8, sc, "no-answer")) {
        u.screen = .no_answer;
    } else if (std.mem.eql(u8, sc, "no-meter")) {
        v.status = .no_meter;
        u.shown = v;
    } else if (std.mem.eql(u8, sc, "set")) {
        u.shown = v;
    } else if (std.mem.eql(u8, sc, "refused")) {
        v.refused = true;
        u.shown = v;
    } else if (std.mem.eql(u8, sc, "remove")) {
        u.shown = v;
        u.screen = .remove;
    } else return false;
    energy_screen.draw(&u, c, 2400);
    return true;
}

// ---- main loop ----------------------------------------------------------------

/// Copy to the framebuffer, row by row (its stride may differ).
fn blitRect(fb: Fb, back: []const u32, r: [4]i32) void {
    const x0: usize = @intCast(std.math.clamp(r[0], 0, @min(fb.width, view.W)));
    const x1: usize = @intCast(std.math.clamp(r[0] + r[2], 0, @min(fb.width, view.W)));
    const y0: usize = @intCast(std.math.clamp(r[1], 0, @min(fb.height, view.H)));
    const y1: usize = @intCast(std.math.clamp(r[1] + r[3], 0, @min(fb.height, view.H)));
    if (x0 >= x1) return;
    for (y0..y1) |y| @memcpy(fb.mem[y * @as(usize, @intCast(fb.stride)) + x0 ..][0 .. x1 - x0], back[y * view.W + x0 ..][0 .. x1 - x0]);
}

/// The settings menu, with what its rows and About show now.
fn openMenu(src: *const Source, version: []const u8, saved: bright.Saved, now_ms: i64) menu.Menu {
    var info: menu.Info = .{ .brightness = saved.step, .boost = saved.boost };
    var un: linux.utsname = undefined;
    if (linux.errno(linux.uname(&un)) == .SUCCESS) info.name.set(std.mem.sliceTo(&un.nodename, 0));
    info.version.set(version);
    var b: [256]u8 = undefined;
    if (readSmall("/etc/netthings-version", &b)) |v| info.image.set(v[0 .. std.mem.indexOfScalar(u8, v, '\n') orelse v.len]);
    if (readSmall("/tmp/wifi-ip", &b)) |v| info.ip.set(v);
    if (readSmall("/tmp/wifi-ssid", &b)) |v| info.ssid.set(v);
    info.trains_only = src.auth == null;
    var lb: [64]u8 = undefined;
    info.local_name.set(localName(&lb));
    return menu.Menu.open(info, now_ms);
}

fn blit(fb: Fb, back: []const u32) void {
    const rows: usize = @intCast(@min(fb.height, view.H));
    const cols: usize = @intCast(@min(fb.width, view.W));
    for (0..rows) |y| @memcpy(fb.mem[y * @as(usize, @intCast(fb.stride)) ..][0..cols], back[y * view.W ..][0..cols]);
}

// ---- the screen brightness (REQ-HOUSE-033) --------------------------------------

/// The pwm-backlight of the device tree (`utils/netthings/dts`).
const backlight_dir = "/sys/class/backlight/backlight";

/// The backlight. It writes sysfs only when the value changes.
const Backlight = struct {
    /// The highest value. 0 when there is no backlight (a PC).
    max: u32 = 0,
    /// The value that this panel wrote last.
    now: ?u32 = null,

    fn open() Backlight {
        var b: [16]u8 = undefined;
        const t = readSmall(backlight_dir ++ "/max_brightness", &b) orelse return .{};
        return .{ .max = std.fmt.parseInt(u32, t, 10) catch 0 };
    }

    fn set(bl: *Backlight, v: u32) void {
        if (bl.max == 0 or bl.now == v) return;
        bl.now = v;
        var b: [16]u8 = undefined;
        const t = std.fmt.bufPrint(&b, "{d}\n", .{v}) catch return;
        if (!writeSmall(backlight_dir ++ "/brightness", t)) std.debug.print("house-panel: cannot set the backlight\n", .{});
    }
};

/// The settings at the start: the settings in `path`, and the step is set
/// on the backlight. With no file, the backlight stays as the kernel set
/// it, and this gives its step.
fn startBrightness(path: [:0]const u8, bl: *Backlight) bright.Saved {
    var b: [32]u8 = undefined;
    if (readSmall(path, &b)) |t| if (bright.parse(t)) |v| {
        bl.set(bright.level(v.step, bl.max));
        std.debug.print("house-panel: brightness {d}, boost {}, from {s}\n", .{ v.step, v.boost, path });
        return v;
    };
    if (bl.max == 0) return .{ .step = 4 };
    const now = readSmall(backlight_dir ++ "/brightness", &b) orelse return .{ .step = 4 };
    return .{ .step = bright.stepOf(std.fmt.parseInt(u32, now, 10) catch bl.max, bl.max) };
}

/// Keep the settings in `path`. Write /cfg (NAND) only when they change.
fn keepBrightness(path: [:0]const u8, saved: bright.Saved) void {
    var b: [32]u8 = undefined;
    if (readSmall(path, &b)) |t| if (bright.parse(t)) |old| if (std.meta.eql(old, saved)) return;
    var vb: [32]u8 = undefined;
    if (writeAtomic(path, bright.format(&vb, saved))) std.debug.print("house-panel: brightness {d}, boost {}, in {s}\n", .{ saved.step, saved.boost, path });
}

// ---- Snake: the best score of this tablet -------------------------------------

/// This tablet's best Snake score, from `path`. 0 when there is no file.
fn readBest(path: [:0]const u8) u32 {
    var b: [16]u8 = undefined;
    const t = readSmall(path, &b) orelse return 0;
    return std.fmt.parseInt(u32, t, 10) catch 0;
}

/// Write the best score so that a power cut cannot leave half a file
/// (REQ-HOUSE-022).
fn writeBest(path: [:0]const u8, v: u32) void {
    var vb: [16]u8 = undefined;
    const text = std.fmt.bufPrint(&vb, "{d}\n", .{v}) catch return;
    _ = writeAtomic(path, text);
}

/// Write `data` to a temp file, then rename it over `path`, so that a
/// power cut cannot leave half a file.
/// The most bytes of the year file that the panel reads at the start.
const year_read_max: usize = 8 << 20;

/// The size of a file in bytes, or null.
fn fileSize(path: [:0]const u8) ?u64 {
    var st: linux.Statx = undefined;
    const rc = linux.statx(linux.AT.FDCWD, path.ptr, 0, .{ .SIZE = true }, &st);
    if (linux.errno(rc) != .SUCCESS) return null;
    return st.size;
}

/// Add `data` (records) at the end of the year file, in one write. A new
/// file gets the header first (REQ-HOUSE-054).
fn appendYear(path: [:0]const u8, data: []const u8) bool {
    const rc = linux.open(path, .{ .ACCMODE = .WRONLY, .CREAT = true, .APPEND = true, .CLOEXEC = true }, 0o600);
    if (linux.errno(rc) != .SUCCESS) return false;
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    var buf: [sensors.Year.append_max + 8]u8 = undefined;
    var out: []const u8 = data;
    if ((fileSize(path) orelse 0) == 0) {
        const m = @import("sensor_year.zig").file_magic;
        @memcpy(buf[0..m.len], m);
        @memcpy(buf[m.len..][0..data.len], data);
        out = buf[0 .. m.len + data.len];
    }
    const r = linux.write(fd, out.ptr, out.len);
    return linux.errno(r) == .SUCCESS and r == out.len;
}

fn writeAtomic(path: [:0]const u8, data: []const u8) bool {
    var tb: [256]u8 = undefined;
    const tmp = std.fmt.bufPrintSentinel(&tb, "{s}.tmp", .{path}, 0) catch return false;
    if (!writeSmall(tmp, data)) {
        std.debug.print("house-panel: cannot write {s}\n", .{tmp});
        return false;
    }
    if (linux.errno(linux.rename(tmp, path)) != .SUCCESS) {
        std.debug.print("house-panel: cannot rename {s}\n", .{tmp});
        return false;
    }
    return true;
}

fn runPanel(gpa: std.mem.Allocator, io: std.Io, client: *std.http.Client, src: *Source, fb_path: [:0]const u8, version: []const u8, best_file: [:0]const u8, flags_file: [:0]const u8, brightness_file: [:0]const u8, sensors_file: [:0]const u8, history_file: [:0]const u8, year_file: [:0]const u8, energy_file: [:0]const u8, glow_base: []const u8, http_port: u16) !void {
    // The first heartbeat, before the slow start-up steps (REQ-HOUSE-057).
    heart.step("start");
    const fb = try openFb(fb_path);
    // The screen brightness that this tablet keeps (REQ-HOUSE-033), and
    // full brightness for 30 s after a tap (REQ-HOUSE-039).
    var bl = Backlight.open();
    var bright_now = startBrightness(brightness_file, &bl);
    var boost: bright.Boost = .{ .on = bright_now.boost };
    const back = try gpa.alloc(u32, @intCast(view.W * view.H));
    const c: cv.Canvas = .{ .pixels = back, .width = view.W, .height = view.H, .stride = view.W };

    var ptrs: [4]Pointer = undefined;
    const nptr = openPointers(&ptrs);
    std.debug.print("house-panel: fb {d}x{d}, {d} pointer(s), {s}{s}\n", .{ fb.width, fb.height, nptr, src.url, if (src.auth != null) " (token)" else "" });

    var data: ?Data = null;
    var last_try: i64 = -1000;
    // The flags: the last good copy now, the server's copy at the first
    // read (REQ-HOUSE-031).
    var cfg: TabletConfig = .{ .file = flags_file };
    cfg.init();
    if (cfg.id.len > 0) std.debug.print("house-panel: tablet id {s}\n", .{cfg.id});
    var last_drawn: i64 = -1;
    // The screen starts paused on the first kind of reading (temperature),
    // and stays where a person leaves it (REQ-HOUSE-013). A tap on a card
    // turns that card only, and a tap on the District box turns it only
    // (REQ-HOUSE-011). A tap on the auto button turns auto mode on or off.
    // In auto mode every card shows the same kind of reading (temp,
    // humidity, CO2, ...), the kind changes every rotate_s seconds, and the
    // District box turns with the cards (REQ-HOUSE-012). Auto mode starts
    // from the first kind. A tap on a card or the District box stops it.
    var step: usize = 0;
    var last_rotate = nowS();
    var auto = false;
    var page: [view.max_rooms]usize = @splat(0);
    var district: usize = 0;
    // The group of cards on show, with more cards than fit in a row
    // (REQ-HOUSE-037).
    var group: usize = 0;
    // The range of the Energy and sensor cards (0: 48h, 1: 7d, 2: 30d).
    // All cards with the switch show the same range. It goes back to 48h
    // after range_return_s with no touch (REQ-HOUSE-053, REQ-HOUSE-055).
    var range: u8 = 0;
    var last_touch = nowS();

    // Wi-Fi setup: open at the start when init found no working Wi-Fi.
    var su: ?setup.Setup = null;
    {
        var b: [16]u8 = undefined;
        if (readSmall("/tmp/wifi-state", &b)) |state| if (!std.mem.eql(u8, state, "ok")) {
            std.debug.print("house-panel: wifi {s}: setup\n", .{state});
            su = openSetup();
        };
    }
    var press_ms: ?i64 = null;
    // The settings menu, and Pong. Wi-Fi setup goes back to the menu when
    // the menu opened it.
    var mn: ?menu.Menu = null;
    var game: ?pong.Game = null;
    var sn: ?snake.Game = null;
    var su_from_menu = false;
    // The sensors of this tablet (REQ-HOUSE-034): the store, the receiver,
    // and the Sensors screen.
    const hub = try gpa.create(Hub);
    const year = try gpa.create(sensors.Year);
    year.* = .{};
    hub.* = .{ .file = sensors_file, .hist_file = history_file, .year_file = year_file, .year = year };
    hub.init();
    // The web page on port 80, on its own thread (REQ-HOUSE-040). It has
    // the live view with the sensor cards, and the sensor history as CSV
    // (REQ-HOUSE-041), from a copy of the store (sensors.Share) that the
    // loop puts after each change. The sensors send their readings to their own port
    // (sensors.port, 8780), which the loop polls: the two servers do not
    // share a port or a thread.
    var share: web.ViewShare = .{};
    const store_share = try gpa.create(sensors.Share);
    store_share.* = .{ .year = year };
    store_share.put(&hub.store);
    var shared_rev = hub.rev;
    // The Energy tile (REQ-HOUSE-049 to REQ-HOUSE-052): the worker reads
    // the Glow API on its own thread. The main loop and the web page read
    // only the copy of the readings (`eshare`). The Energy screen talks to
    // the worker through `elink`.
    const elink = try gpa.create(energy.Link);
    elink.* = .{};
    const eshare = try gpa.create(energy.Share);
    eshare.* = .{};
    startEnergy(gpa, io, energy_file, glow_base, elink, eshare);
    const edata = try gpa.create(energy.Data);
    const ecards = try gpa.create(energy.Cards);
    var ex: ?energy_screen.Ui = null;
    var site: web.Site = .{ .history = store_share.history(), .store = store_share, .energy = eshare, .view = &share, .wasm_gz = wasm_gz };
    startWeb(gpa, &site, http_port);
    var sx: ?sensor_screen.Ui = null;
    var real_net: RealNet = .{};
    var merged: model.Dashboard = undefined;
    var merged_rooms: [max_cards]model.Room = undefined;

    while (true) {
        // The heartbeat goes up on each screen: each screen passes here
        // (REQ-HOUSE-057).
        heart.tick(if (game != null) "pong" else if (sn != null) "snake" else if (su != null) "setup" else if (sx != null) "sensors" else if (ex != null) "energy" else if (mn != null) "menu" else "draw");
        // Any tap gives full brightness for 30 s, and the tap still does
        // its normal action. On the Brightness screen the backlight shows
        // the chosen step, so that a person can judge it.
        {
            const ms = nowMs();
            if (touched) boost.tap(ms);
            touched = false;
            if (mn) |m| if (m.screen == .brightness) boost.stop();
            bl.set(boost.backlight(bright_now.step, bl.max, ms));
        }

        // Readings first: the sensor waits for the answer (REQ-HOUSE-036).
        const got_reading = hub.poll(wallS(), if (sx) |*x| x.scanning() else false);
        // A sensor that was paired before sends a reading while "Add
        // sensor" scans: adopt it (REQ-HOUSE-048).
        if (hub.stranger) |st| {
            hub.stranger = null;
            if (sx) |*x| if (x.adopt(st.rep.id, st.rep.reading, st.ip.get(), wallS(), &hub.store)) |i| {
                x.changed = false;
                hub.storeChanged();
                // It is awake now: the visit turns its setup network off.
                hub.awake[i] = true;
                std.debug.print("house-panel: sensors: adopted a sensor that was paired before, from {s}\n", .{st.ip.get()});
            };
        }
        // Pong first: it skips the fetch, which can stop the loop for
        // seconds. The panel fetches when the game ends.
        if (game) |*g| {
            const ms = nowMs();
            var cs: [pong.max_contacts]pong.Contact = undefined;
            var n: usize = 0;
            for (ptrs[0..nptr]) |*p| {
                _ = pollTouch(p, view.W, view.H);
                n += contacts(p, view.W, view.H, cs[n..]);
            }
            if (g.update(cs[0..n], ms) == .exit) {
                game = null;
                last_try = -1000;
                last_drawn = -1;
                std.debug.print("house-panel: pong: exit\n", .{});
                continue;
            }
            var rects: [8][4]i32 = undefined;
            const k = g.drawChanged(c, ms, &rects);
            for (rects[0..k]) |r| blitRect(fb, back, r);
            sleepMs(@intCast(std.math.clamp(frame_ms - (nowMs() - ms), 1, frame_ms)));
            continue;
        }

        // Snake, the same way as Pong (REQ-HOUSE-022).
        if (sn) |*g| {
            const ms = nowMs();
            var cs: [snake.max_contacts]snake.Contact = undefined;
            var n: usize = 0;
            for (ptrs[0..nptr]) |*p| {
                _ = pollTouch(p, view.W, view.H);
                n += contacts(p, view.W, view.H, cs[n..]);
            }
            const best = g.best;
            switch (g.update(cs[0..n], ms)) {
                .exit => {
                    sn = null;
                    last_try = -1000;
                    last_drawn = -1;
                    std.debug.print("house-panel: snake: exit\n", .{});
                    continue;
                },
                .over => {
                    std.debug.print("house-panel: snake: over, score {d}\n", .{g.score});
                    // The best score stays on the tablet (REQ-HOUSE-023).
                    if (g.best > best) writeBest(best_file, g.best);
                },
                .none => {},
            }
            var rects: [16][4]i32 = undefined;
            const k = g.drawChanged(c, &rects);
            for (rects[0..k]) |r| blitRect(fb, back, r);
            sleepMs(@intCast(std.math.clamp(frame_ms - (nowMs() - ms), 1, frame_ms)));
            continue;
        }

        const now = nowS();
        var dirty = got_reading;
        const wall = wallS();
        // No fetch while the tablet is on the sensor's setup network: the
        // client would wait for a server that it cannot reach.
        const off_home = if (sx) |*x| x.offHome() else false;
        hub.tick(nowMs(), wall, off_home);
        if (hub.imported) {
            hub.imported = false;
            dirty = true;
        }
        // A new copy of the store for the web page.
        if (hub.rev != shared_rev) {
            shared_rev = hub.rev;
            store_share.put(&hub.store);
        }

        if (!off_home and now - last_try >= fetch_every_s) {
            last_try = now;
            if (fetch(gpa, client, src)) |d| {
                if (data) |*old| old.arena.deinit();
                data = d;
                share.put(d.raw, d.at);
                dirty = true;
            } else |err| std.debug.print("house-panel: fetch failed: {s}\n", .{@errorName(err)});
        }
        if (!off_home) {
            const shown = cfg.flags;
            cfg.refresh(client, src, now);
            if (!std.meta.eql(shown, cfg.flags)) dirty = true;
        }

        if (auto and now - last_rotate >= rotate_s) {
            last_rotate = now;
            step += 1;
            dirty = true;
        }
        // The dashboard on show: the tablet's own sensors first, then the
        // rooms of the server.
        if (range != 0 and now - last_touch >= range_return_s) {
            range = 0;
            dirty = true;
        }
        elink.setRange(range);
        _ = eshare.copy(edata);
        const erooms = ecards.buildRange(edata, wall, if (data) |*d| d.dash.now else wall, if (data) |*d| d.dash.history_hours else energy.history_hours, range, true);
        const shown_dash: ?*const model.Dashboard = hub.withSensors(if (data) |*d| &d.dash else null, &merged, &merged_rooms, wall, erooms, range);
        if (auto) {
            if (shown_dash) |d| {
                view.autoPages(d, step, &page);
                group = view.autoGroup(d.rooms.len, step);
            }
            district = step;
        }

        reapChildren();
        const ms = nowMs();
        if (su) |*x| {
            if (x.scanning) {
                var sb: [65536]u8 = undefined;
                if (readSmall(scan_file, &sb)) |text| {
                    x.setScan(text);
                    std.debug.print("house-panel: scan: {d} networks\n", .{x.n});
                }
            }
            if (x.screen == .connecting) {
                var rb: [128]u8 = undefined;
                if (readSmall(result_file, &rb)) |r| {
                    _ = linux.unlink(result_file);
                    const ok = std.mem.startsWith(u8, r, "ok");
                    const msg = std.mem.trim(u8, r[@min(r.len, @as(usize, if (ok) 2 else 4))..], " ");
                    var mb: [96]u8 = undefined;
                    x.setResult(ok, if (ok) std.fmt.bufPrint(&mb, "Address {s}", .{msg}) catch msg else msg);
                    if (ok) x.setCurrent(x.chosenSsid(), msg);
                    std.debug.print("house-panel: wifi-apply: {s}\n", .{r});
                }
            }
            if (x.screen == .forgetting) {
                var rb: [128]u8 = undefined;
                if (readSmall(forget_file, &rb)) |r| {
                    _ = linux.unlink(forget_file);
                    const ok = std.mem.eql(u8, r, "ok");
                    x.setForgotten(ok, std.mem.trim(u8, r[@min(r.len, 4)..], " "));
                    std.debug.print("house-panel: wifi-forget: {s}\n", .{r});
                }
            }
            for (ptrs[0..nptr]) |*p| {
                const t = pollTouch(p, view.W, view.H);
                if (t.down) |d| x.press(d[0], d[1]);
                if (t.move) |m| x.move(m[0], m[1]);
                if (t.up) |u| switch (x.release(u[0], u[1], ms)) {
                    .none => {},
                    .close => {
                        su = null;
                        last_try = -1000; // fetch now: the network may be new
                        if (su_from_menu) mn = openMenu(src, version, bright_now, ms);
                        su_from_menu = false;
                        break;
                    },
                    .rescan => startScan(x),
                    .connect => {
                        var cb: [512]u8 = undefined;
                        const conf = x.writeConf(&cb) catch "";
                        _ = linux.unlink(result_file);
                        if (conf.len > 0 and writeSmall("/tmp/wifi-new.conf", conf) and writeSmall("/tmp/wifi-new.ssid", x.chosenSsid())) {
                            x.started_ms = ms;
                            spawnSh("/bin/wifi-apply /tmp/wifi-new.conf");
                        } else x.setResult(false, "Cannot write the settings.");
                    },
                    .forget => {
                        // wifi-forget stops Wi-Fi and removes the saved
                        // network (REQ-HOUSE-024, REQ-NETTHINGS-012).
                        _ = linux.unlink(forget_file);
                        x.started_ms = ms;
                        spawnSh("/bin/wifi-forget");
                    },
                };
            }
            if (su) |*y| {
                setup.draw(y, c, ms);
                blit(fb, back);
                sleepMs(33);
                continue;
            }
            dirty = true;
        }

        // The Sensors screen (REQ-HOUSE-037), from the menu.
        if (sx) |*x| {
            x.tick(ms, wall, &hub.store, real_net.net());
            if (x.changed) {
                x.changed = false;
                hub.storeChanged();
            }
            for (ptrs[0..nptr]) |*p| {
                const t = pollTouch(p, view.W, view.H);
                if (t.down) |d| x.press(d[0], d[1], ms);
                if (t.move) |mv| x.move(mv[0], mv[1], ms);
                if (t.up) |u| {
                    const a = x.release(u[0], u[1], ms, &hub.store);
                    if (x.changed) {
                        x.changed = false;
                        hub.storeChanged();
                    }
                    // Delete all readings: RAM now, and /cfg now
                    // (REQ-HOUSE-046).
                    if (x.cleared) {
                        x.cleared = false;
                        hub.rev +%= 1;
                        hub.saveHistory(wall);
                        std.debug.print("house-panel: sensors: all readings deleted\n", .{});
                    }
                    switch (a) {
                        .none => {},
                        .close => {
                            sx = null;
                            mn = openMenu(src, version, bright_now, ms);
                            break;
                        },
                        // Done after a pairing: the home screen
                        // (REQ-HOUSE-034).
                        .home => {
                            sx = null;
                            mn = null;
                            break;
                        },
                        .add => {
                            var ib: [32]u8 = undefined;
                            x.startPair(readHome(), readSmall("/tmp/wifi-ip", &ib) orelse "", ms);
                            std.debug.print("house-panel: add sensor\n", .{});
                        },
                    }
                }
            }
            if (sx) |*y| {
                if (y.idle(ms)) {
                    sx = null;
                } else {
                    sensor_screen.draw(y, c, ms, wall, &hub.store);
                    blit(fb, back);
                    sleepMs(33);
                    continue;
                }
            }
            if (mn != null) continue;
            dirty = true;
        }

        // The Energy screen (REQ-HOUSE-050), from the menu.
        if (ex) |*x| {
            x.sync(elink.view());
            for (ptrs[0..nptr]) |*p| {
                const t = pollTouch(p, view.W, view.H);
                if (t.down) |d| x.press(d[0], d[1], ms);
                if (t.move) |mv| x.move(mv[0], mv[1], ms);
                if (t.up) |u| switch (x.release(u[0], u[1], ms)) {
                    .none => {},
                    .close => {
                        x.wipe();
                        ex = null;
                        mn = openMenu(src, version, bright_now, ms);
                        break;
                    },
                    .submit => {
                        elink.submit(x.email.get(), x.password.get());
                        std.debug.print("house-panel: energy: checking a Bright account\n", .{});
                    },
                    .remove => elink.remove(),
                };
            }
            if (ex) |*y| {
                if (y.idle(ms)) {
                    y.wipe();
                    ex = null;
                } else {
                    energy_screen.draw(y, c, ms);
                    blit(fb, back);
                    sleepMs(33);
                    continue;
                }
            }
            if (mn != null) continue;
            dirty = true;
        }

        if (mn) |*m| {
            // A tap that starts on the Brightness screen gives no boost,
            // also the tap on Close.
            const judging = m.screen == .brightness;
            for (ptrs[0..nptr]) |*p| {
                const t = pollTouch(p, view.W, view.H);
                if (t.down) |d| m.press(d[0], d[1], ms);
                if (t.move) |mv| m.move(mv[0], mv[1], ms);
                if (t.up) |u| switch (m.release(u[0], u[1], ms)) {
                    .none => {},
                    .close => {
                        mn = null;
                        break;
                    },
                    .wifi => {
                        mn = null;
                        su = openSetup();
                        su_from_menu = true;
                        break;
                    },
                    .sensors => {
                        mn = null;
                        sx = sensor_screen.Ui.open(ms);
                        break;
                    },
                    .energy => {
                        mn = null;
                        ex = energy_screen.Ui.open(ms, elink.view());
                        break;
                    },
                    .pong => {
                        mn = null;
                        game = pong.Game.init(ms);
                        game.?.drawAll(c, ms);
                        blit(fb, back);
                        std.debug.print("house-panel: pong\n", .{});
                        break;
                    },
                    .snake => {
                        mn = null;
                        sn = snake.Game.init(ms, readBest(best_file));
                        sn.?.drawAll(c);
                        blit(fb, back);
                        std.debug.print("house-panel: snake\n", .{});
                        break;
                    },
                    .brightness, .boost => keepBrightness(brightness_file, .{ .step = m.info.brightness, .boost = m.info.boost }),
                };
                // A finger on the brightness boxes sets the step at once.
                if (mn) |m1| {
                    bright_now = .{ .step = m1.info.brightness, .boost = m1.info.boost };
                    boost.on = bright_now.boost;
                    if (judging or m1.screen == .brightness) {
                        boost.stop();
                        touched = false;
                        bl.set(bright.level(bright_now.step, bl.max));
                    }
                }
            }
            if (mn) |*m2| {
                if (m2.idle(ms)) {
                    mn = null;
                } else {
                    menu.draw(m2, c);
                    blit(fb, back);
                    sleepMs(50);
                    continue;
                }
            }
            if (su != null or game != null or sn != null or sx != null or ex != null) continue;
            dirty = true;
        }

        if (press_ms) |p0| if (ms - p0 >= long_press_ms) {
            press_ms = null;
            mn = openMenu(src, version, bright_now, ms);
            std.debug.print("house-panel: long press: menu\n", .{});
            continue;
        };

        for (ptrs[0..nptr]) |*p| {
            const tt = pollTouch(p, view.W, view.H);
            if (tt.down) |d| {
                const sc = status_corner;
                press_ms = if (d[0] >= sc[0] and d[0] < sc[0] + sc[2] and d[1] >= sc[1] and d[1] < sc[1] + sc[3]) ms else null;
            }
            if (tt.move) |m| if (press_ms != null) {
                const sc = status_corner;
                if (!(m[0] >= sc[0] - 20 and m[1] < sc[1] + sc[3] + 20)) press_ms = null;
            };
            const t = tt.up orelse continue;
            press_ms = null;
            std.debug.print("house-panel: tap {d},{d}\n", .{ t[0], t[1] });
            dirty = true;
            last_touch = now;
            if (view.hitCog(t[0], t[1])) {
                // The cog opens the settings menu (REQ-HOUSE-018,
                // REQ-HOUSE-019).
                mn = openMenu(src, version, bright_now, ms);
                std.debug.print("house-panel: cog: menu\n", .{});
                continue;
            }
            if (view.hitAutoButton(t[0], t[1])) {
                auto = !auto;
                step = 0;
                last_rotate = now;
                continue;
            }
            if (shown_dash) |d| {
                const n = d.rooms.len;
                if (view.groups(n) > 1) {
                    const pr = view.pagerRect();
                    if (t[0] >= pr[0] and t[0] < pr[0] + pr[2] and t[1] >= pr[1] and t[1] < pr[1] + pr[3]) {
                        group += 1;
                        auto = false;
                        continue;
                    }
                }
                const shown = view.shownRooms(d.rooms, group);
                for (shown, 0..) |room, k| {
                    const r = view.cardRect(k, n);
                    // A tap on the range switch changes the range, not the
                    // metric (REQ-HOUSE-053).
                    if (view.rangeHit(room, r, t[0], t[1])) |rg| {
                        range = rg;
                        continue;
                    }
                    if (t[0] >= r[0] and t[0] < r[0] + r[2] and t[1] >= r[1] and t[1] < r[1] + r[3]) {
                        page[k] += 1;
                        auto = false;
                    }
                }
                const r = view.districtRect(n);
                if (t[0] >= r[0] and t[0] < r[0] + r[2] and t[1] >= r[1] and t[1] < r[1] + r[3]) {
                    district += 1;
                    auto = false;
                }
            }
        }

        if (dirty or now != last_drawn) {
            last_drawn = now;
            var st: view.State = .{ .local_s = 0, .page = page, .group = group, .district = district, .auto = auto, .version = version, .tablet_id = cfg.shownId(), .range = range };
            if (range != 0) st.range_left = 1 - @as(f32, @floatFromInt(now - last_touch)) / @as(f32, @floatFromInt(range_return_s));
            if (data) |*d| {
                st.local_s = d.dash.now + (now - d.at) + @as(i64, d.dash.tz_offset_min) * 60;
                st.data_age_s = now - d.at;
                st.server_now = d.dash.now + (now - d.at);
            } else if (shown_dash) |d| {
                // Sensors and no server data: the tablet's own clock.
                st.local_s = wall + @as(i64, d.tz_offset_min) * 60;
                st.server_now = wall;
            }
            view.draw(c, shown_dash, st);
            blit(fb, back);
        }
        sleepMs(50);
    }
}
