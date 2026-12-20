import Foundation

/// Locale-aware formatting for every displayed date, time, duration, count, percentage and speed
/// (story 383; screen spec §0.2 rule 11). Views call these instead of building strings from numbers,
/// so values follow the player's locale and translations never concatenate fragments.
///
/// Percentages are computed by `pct(n, d)` (Rules §7) and only formatted here. Unit conversion
/// belongs to the Units module; `speed` formats a value in the unit it is given.
enum JovraFormat {
    /// "Oct 7, 2026" / "7 oct 2026".
    static func date(_ date: Date, locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    /// "2:05 PM" / "14:05".
    static func time(_ date: Date, locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    /// Time on court: "6h 42m", "54m" / "6 h 42 min". Truncated to whole minutes, never rounded up,
    /// so a total is never overstated.
    static func duration(seconds: Double, locale: Locale = .autoupdatingCurrent) -> String {
        let minutes = wholeSeconds(seconds) / 60
        let style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: .narrow)
            .locale(locale)
        return Duration.seconds(minutes * 60).formatted(style)
    }

    /// Timecodes: "12:46", and "1:02:03" past an hour.
    static func clock(seconds: Double, locale: Locale = .autoupdatingCurrent) -> String {
        let whole = wholeSeconds(seconds)
        let pattern: Duration.TimeFormatStyle.Pattern = whole >= 3_600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(whole).formatted(Duration.TimeFormatStyle(pattern: pattern).locale(locale))
    }

    /// A clip boundary on the session clock with tenths: "0:10.4", and "1:02:03.5" past an hour. Tenths are
    /// truncated, so a boundary is never shown later than it is.
    static func clipTime(ms: Int, locale: Locale = .autoupdatingCurrent) -> String {
        let value = clipDuration(ms)
        let pattern: Duration.TimeFormatStyle.Pattern = value >= .seconds(3_600)
            ? .hourMinuteSecond(padHourToLength: 1, fractionalSecondsLength: 1, roundFractionalSeconds: .towardZero)
            : .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 1, roundFractionalSeconds: .towardZero)
        return value.formatted(Duration.TimeFormatStyle(pattern: pattern).locale(locale))
    }

    /// `clipTime` as VoiceOver reads it: "1.5 seconds", "1 minute, 2.5 seconds".
    static func spokenClipTime(ms: Int, locale: Locale = .autoupdatingCurrent) -> String {
        clipDuration(ms).formatted(Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes, .seconds], width: .wide,
            zeroValueUnits: .hide, fractionalPart: .show(length: 1, rounded: .towardZero)).locale(locale))
    }

    private static func clipDuration(_ ms: Int) -> Duration {
        .milliseconds(min(max(0, ms), maximumSeconds * 1_000))
    }

    /// The largest value `duration` and `clock` format: about 31.7 years, far past any recording, and
    /// small enough that `Duration.seconds` and the minute arithmetic cannot overflow.
    static let maximumSeconds = 1_000_000_000

    /// Whole seconds, truncated; 0 for negative, NaN or infinite input; clamped to `maximumSeconds`, so
    /// converting to `Int` can never trap.
    private static func wholeSeconds(_ seconds: Double) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int(min(seconds, Double(maximumSeconds)))
    }

    /// "12,345" / "12.345".
    static func count(_ value: Int, locale: Locale = .autoupdatingCurrent) -> String {
        value.formatted(IntegerFormatStyle<Int>(locale: locale))
    }

    /// A whole percentage already computed by `pct`: "67%" / "67 %".
    static func percent(_ value: Int, locale: Locale = .autoupdatingCurrent) -> String {
        (Double(value) / 100).formatted(FloatingPointFormatStyle<Double>.Percent(locale: locale).precision(.fractionLength(0)))
    }

    /// A short length with tenths, "8.4s" / "8,4 s", for a rally or the time between two hits.
    static func seconds(ms: Int, locale: Locale = .autoupdatingCurrent) -> String {
        Measurement(value: Double(max(0, ms)) / 1_000, unit: UnitDuration.seconds).formatted(
            .measurement(width: .narrow, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1)))
                .locale(locale)
        )
    }

    /// "104 mph", "167 km/h": whole units, in the unit given.
    static func speed(_ value: Double, unit: UnitSpeed, locale: Locale = .autoupdatingCurrent) -> String {
        Measurement(value: value, unit: unit).formatted(
            .measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0)))
                .locale(locale)
        )
    }
}
