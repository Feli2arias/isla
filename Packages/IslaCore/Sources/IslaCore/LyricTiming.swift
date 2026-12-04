import Foundation

/// When the visible lyric line changes, so views redraw only at those moments
/// instead of checking the clock many times a second.
public enum LyricTiming {
    /// Dates (after `start`) when the line being sung changes.
    /// - Parameters:
    ///   - lineTimes: start time of each line in the song, ascending.
    ///   - elapsed: playback position at `anchor`.
    ///   - lead: how early a line is shown (`index(at:)` adds this to the position).
    ///   - limit: at most this many dates; the view asks again after the last one.
    public static func changeDates(
        lineTimes: [TimeInterval],
        elapsed: TimeInterval,
        anchor: Date,
        isPlaying: Bool,
        duration: TimeInterval,
        lead: TimeInterval,
        from start: Date,
        limit: Int = 64
    ) -> [Date] {
        guard isPlaying else { return [] }
        // A hair late so the position is surely past the line's start when the view redraws.
        let nudge = 0.01
        var dates: [Date] = []
        for time in lineTimes {
            let position = time - lead
            if duration > 0, position > duration { break }
            let date = anchor.addingTimeInterval(position - elapsed + nudge)
            guard date > start else { continue }
            dates.append(date)
            if dates.count == limit { break }
        }
        return dates
    }
}
