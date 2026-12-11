//! The JSON from GET /api/house/dashboard (house-panel server).

pub const Metric = struct {
    metric: []const u8,
    label: []const u8,
    unit: []const u8,
    decimals: u8 = 0,
    now: ?f64 = null,
    age_s: ?i64 = null,
    series: []const ?f64 = &.{},
    /// Text before the value, for example "£" (the Energy tile,
    /// REQ-HOUSE-049).
    prefix: []const u8 = "",
    /// The label in the tray under the graph, with the unit after the
    /// value. Empty: `label`, and no unit.
    tray_label: []const u8 = "",
    /// A line under the big value in place of the low and high values,
    /// for example "Updated 14:30". Empty: the low and high values.
    note: []const u8 = "",
    /// The smallest y span of the graph. Null: the default of view.zig.
    min_span: ?f64 = null,
    /// The graph draws one bar for each point (a half-hour of the Energy
    /// tile), from 0. A missing point is a gap. Null: a line.
    bars: bool = false,
    /// A small line after the big number: "(plus provider charges)". When
    /// it does not fit beside the number, it goes under the tray.
    aside: []const u8 = "",
    /// The unit of the graph, on the row of `note`, at the left: "Pence
    /// per half hour".
    graph_unit: []const u8 = "",
    /// A shorter `note` ("17:00"), for a card where `graph_unit` and
    /// `note` do not fit on one row.
    note_short: []const u8 = "",
    /// Unix seconds at the end of the last point of `series`, for `marks`.
    end_s: ?i64 = null,
    /// Times (Unix seconds) that get a faint dotted line in the graph: each
    /// UK midnight of the Energy tile.
    marks: []const i64 = &.{},
    /// The seconds of one point of `series`: 1800 (a half-hour), 3 hours
    /// (7d) or a day (30d) (REQ-HOUSE-053).
    slot_s: i64 = 1800,
    /// The x labels under the graph (left, middle, right). Empty: from
    /// the hours ("-48h", "-24h", "now").
    x_labels: []const []const u8 = &.{},
    /// The marks are day lines: fainter, with no "00:00" label.
    marks_faint: bool = false,
    /// A band behind the line, from `band_lo` to `band_hi` at each point:
    /// the daily minimum and maximum of each day column of 30d on a sensor card
    /// (REQ-HOUSE-055). Empty: no band.
    band_lo: []const ?f64 = &.{},
    band_hi: []const ?f64 = &.{},
};

/// The x labels of the ranges 7d and 30d (REQ-HOUSE-053, REQ-HOUSE-055).
pub const week_x_labels = [_][]const u8{ "-7d", "-3.5d", "now" };
pub const month_x_labels = [_][]const u8{ "-30d", "-15d", "now" };

pub const Room = struct {
    id: []const u8,
    name: []const u8,
    metrics: []const Metric,
    /// A reading older than this (seconds) shows as stale. Null: 15
    /// minutes. The tablet's own sensors report only a change, so their
    /// cards use a longer time (sensors.zig).
    stale_s: ?i64 = null,
    /// The card keeps its own y axis, also next to a card with the same
    /// metric (the Energy tile, REQ-HOUSE-049).
    own_axis: bool = false,
    /// The card has the range switch "48h | 7d | 30d" (the Energy and
    /// sensor cards on the tablet, REQ-HOUSE-053, REQ-HOUSE-055).
    ranges: bool = false,
};

pub const Line = struct {
    name: []const u8,
    status: []const u8,
    severity: i32 = 0,
    reason: ?[]const u8 = null,
};

pub const Departure = struct {
    sched: []const u8,
    exp: []const u8 = "",
    dest: []const u8,
    plat: []const u8 = "",
    status: []const u8 = "",
};

pub const TubeTrain = struct {
    /// When the train is due (Unix seconds).
    at: i64,
    /// True: TfL tracks this train. False: from the timetable.
    live: bool = false,
};

pub const TubeDir = struct {
    name: []const u8,
    /// What the panel shows for the direction ("Wimbledon" for Westbound).
    label: []const u8 = "",
    towards: []const u8 = "",
    trains: []const TubeTrain = &.{},
    /// The timetable for the next hours (Unix seconds), for when the live
    /// feed is stale.
    schedule: []const i64 = &.{},
};

pub const Tube = struct {
    station: []const u8 = "",
    dirs: []const TubeDir = &.{},
};

pub const Transit = struct {
    line_updated: ?i64 = null,
    tube_updated: ?i64 = null,
    departures_updated: ?i64 = null,
    line: ?Line = null,
    tube: ?Tube = null,
    station: []const u8 = "",
    departures: []const Departure = &.{},
};

pub const Weather = struct {
    temp: f64,
    feels: f64 = 0,
    code: i32 = 0,
    is_day: bool = true,
    wind_kmh: i32 = 0,
    hi: f64 = 0,
    lo: f64 = 0,
    rain_pct: i32 = 0,
    sunrise: []const u8 = "",
    sunset: []const u8 = "",
    updated: ?i64 = null,
};

pub const Dashboard = struct {
    now: i64,
    tz_offset_min: i32 = 0,
    date: []const u8 = "",
    history_hours: i32 = 48,
    rooms: []const Room = &.{},
    weather: ?Weather = null,
    transit: Transit = .{},
};
