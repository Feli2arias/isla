import IslaCore
import SwiftUI

/// What an agent's mascot is up to.
enum CritterMood: Equatable, Sendable {
    /// Walks back and forth while the agent works.
    case working
    /// Stops and hops with a yellow "!" over its head: the agent is waiting for you.
    case needsYou
    /// Jumps with sparkles for a few seconds when the agent finishes.
    case celebrating
    /// Sits with its eyes closed while little "z"s float up. Redraws twice a second.
    case sleeping
}

/// A little pixel-art mascot that lives in the closed notch, on a 14 × 10 grid.
/// Redraws at most 10 times a second (2 when sleeping), cheaper than a symbol effect at full
/// display refresh, and not at all with Reduce Motion on.
struct AgentCritter: View {
    let family: MascotFamily
    let mood: CritterMood
    /// Room to move, in points, beyond the mascot's own width.
    let travel: CGFloat
    let pixel: CGFloat
    /// Snapshots only: draws this frame instead of following the clock.
    private let fixedTick: Int?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let columns = 14
    static let rows = 10

    init(kind: AgentKind, mood: CritterMood = .working, travel: CGFloat = 18, pixel: CGFloat = 1.8) {
        self.init(family: MascotFamily(kind), mood: mood, travel: travel, pixel: pixel, fixedTick: nil)
    }

    init(kind: AgentKind, mood: CritterMood, travel: CGFloat, pixel: CGFloat, fixedTick: Int?) {
        self.init(family: MascotFamily(kind), mood: mood, travel: travel, pixel: pixel, fixedTick: fixedTick)
    }

    init(family: MascotFamily, mood: CritterMood = .working, travel: CGFloat = 18, pixel: CGFloat = 1.8) {
        self.init(family: family, mood: mood, travel: travel, pixel: pixel, fixedTick: nil)
    }

    init(family: MascotFamily, mood: CritterMood, travel: CGFloat, pixel: CGFloat, fixedTick: Int?) {
        self.family = family
        self.mood = mood
        self.travel = travel
        self.pixel = pixel
        self.fixedTick = fixedTick
    }

    var width: CGFloat { CGFloat(Self.columns) * pixel }

    var body: some View {
        Group {
            if let fixedTick {
                sprite(CritterFrame(mood: mood, tick: fixedTick))
            } else if reduceMotion {
                sprite(CritterFrame(mood: mood, tick: 1, isStill: true))
            } else {
                let interval = CritterFrame.interval(for: mood)
                TimelineView(.periodic(from: .now, by: interval)) { context in
                    sprite(CritterFrame(mood: mood, tick: Int(context.date.timeIntervalSinceReferenceDate / interval)))
                }
            }
        }
        .frame(width: width + travel, alignment: .leading)
    }

    private func sprite(_ frame: CritterFrame) -> some View {
        let sprite = Mascots.sprite(for: family)
        // Walking glides smoothly; standing still snaps to whole points so the pixels stay crisp.
        let x = travel * frame.position
        return Canvas { context, _ in
            sprite.draw(in: &context, pixel: pixel, frame: frame)
            MoodEffects.draw(in: &context, pixel: pixel, frame: frame, sprite: sprite)
        }
        .frame(width: width, height: CGFloat(Self.rows) * pixel)
        .offset(x: frame.isWalking ? x : x.rounded())
    }
}

/// Which mascot draws an agent: Chispa for Claude, Bit for Codex, Mochi for every other agent.
enum MascotFamily: CaseIterable, Sendable {
    case chispa, bit, mochi

    /// Claude and Codex get their own mascots; any other agent gets Mochi.
    init(_ kind: AgentKind) {
        self = kind == .claude ? .chispa : kind == .codex ? .bit : .mochi
    }
}

/// Picks the drawings. The public build ships Isla's own mascots; a personal build
/// (`Isla/Personal` present, see scripts/install.sh) can swap in private ones for Claude and
/// Codex. Mochi is the same in both.
enum Mascots {
    static func sprite(for kind: AgentKind) -> any CritterSprite.Type {
        sprite(for: MascotFamily(kind))
    }

    static func sprite(for family: MascotFamily) -> any CritterSprite.Type {
        switch family {
        #if PERSONAL_MASCOTS
        case .chispa: ClawdSprite.self
        case .bit: CodexSprite.self
        #else
        case .chispa: ChispaSprite.self
        case .bit: BitSprite.self
        #endif
        case .mochi: MochiSprite.self
        }
    }
}

/// A mascot drawing. Sprites draw the body; `MoodEffects` adds the "!", sparkles and "z"s.
protocol CritterSprite {
    /// Grid cell of the "!" dot; its bar sits two and three rows above.
    static var alertAnchor: (column: Int, row: Int) { get }
    /// Top-left grid cell where the first "z" appears.
    static var snoreOrigin: (column: Int, row: Int) { get }
    /// Tint for half of the celebration sparkles.
    static var sparkleTint: Color { get }
    static func draw(in context: inout GraphicsContext, pixel: CGFloat, frame: CritterFrame)
}

/// Everything about one moment of the animation, derived from the mood and a frame counter.
struct CritterFrame {
    let mood: CritterMood
    let tick: Int
    /// Reduce Motion: no travel, no jumps, just a pose and the mood's mark.
    var isStill = false

    static func interval(for mood: CritterMood) -> TimeInterval {
        mood == .sleeping ? 0.5 : 0.1
    }

    private var seconds: Double { Double(tick) * Self.interval(for: mood) }
    /// Back and forth every 3 s.
    private var lap: Double { (seconds / 1.5).truncatingRemainder(dividingBy: 2) }

    var isWalking: Bool { mood == .working && !isStill }
    /// Where it stands inside its travel, 0 (left) to 1 (right).
    var position: CGFloat { isWalking ? CGFloat(lap < 1 ? lap : 2 - lap) : 0.5 }
    var facingRight: Bool { !isWalking || lap < 1 }
    /// Walk cycle: 0 or 1, five steps a second.
    var step: Int { isWalking ? (tick / 2) % 2 : 0 }
    /// Rows the body is raised: a bob while walking, hops when calling you, jumps when celebrating.
    var lift: Int {
        guard !isStill else { return 0 }
        switch mood {
        case .working: return step
        case .needsYou: return Self.hops[tick % Self.hops.count]
        case .celebrating: return Self.jump[tick % Self.jump.count]
        case .sleeping: return 0
        }
    }
    var isSitting: Bool { mood == .sleeping }
    /// A quick blink every few seconds while working.
    var isBlinking: Bool { isWalking && tick % 37 < 2 }

    /// Two quick hops, then a breath.
    private static let hops = [0, 1, 1, 0, 1, 1, 0, 0, 0, 0, 0, 0]
    private static let jump = [0, 1, 2, 2, 2, 1, 0, 0]
}

/// Draws string pixel art: each character is a palette key, "." is see-through.
enum PixelArt {
    /// One pixel, with a hair of overlap so neighbors don't show seams.
    static func dot(_ context: inout GraphicsContext, _ x: Int, _ y: Int, _ pixel: CGFloat, _ color: Color) {
        let rect = CGRect(x: CGFloat(x) * pixel, y: CGFloat(y) * pixel, width: pixel, height: pixel).insetBy(dx: -0.2, dy: -0.2)
        context.fill(Path(rect), with: .color(color))
    }

    static func draw(_ art: [String], palette: [Character: Color], column: Int, row: Int, flipped: Bool = false,
                     in context: inout GraphicsContext, pixel: CGFloat) {
        let width = art.map(\.count).max() ?? 0
        for (y, line) in art.enumerated() {
            for (x, character) in line.enumerated() {
                guard let color = palette[character] else { continue }
                dot(&context, column + (flipped ? width - 1 - x : x), row + y, pixel, color)
            }
        }
    }
}

/// The marks each mood adds around any mascot.
enum MoodEffects {
    static let alert = Color(red: 1, green: 0.84, blue: 0.24)
    static let alertBright = Color(red: 1, green: 0.95, blue: 0.7)
    static let snore = Color(red: 0.8, green: 0.84, blue: 1)

    static func draw(in context: inout GraphicsContext, pixel: CGFloat, frame: CritterFrame, sprite: any CritterSprite.Type) {
        switch frame.mood {
        case .working: break
        case .needsYou: exclamation(&context, pixel, frame, sprite.alertAnchor)
        case .celebrating: sparkles(&context, pixel, frame, sprite.sparkleTint)
        case .sleeping: snores(&context, pixel, frame, sprite.snoreOrigin)
        }
    }

    /// A yellow "!" that flashes brighter in time with the hops.
    private static func exclamation(_ context: inout GraphicsContext, _ pixel: CGFloat, _ frame: CritterFrame,
                                    _ anchor: (column: Int, row: Int)) {
        let color = !frame.isStill && frame.lift > 0 ? alertBright : alert
        for row in [anchor.row - 3, anchor.row - 2, anchor.row] {
            PixelArt.dot(&context, anchor.column, row, pixel, color)
        }
    }

    /// Sparkles popping at the corners, one after another: a dot, a little cross, a dot.
    private static func sparkles(_ context: inout GraphicsContext, _ pixel: CGFloat, _ frame: CritterFrame, _ tint: Color) {
        let spots = [(1, 1), (12, 2), (12, 7), (1, 6)]
        for (index, spot) in spots.enumerated() {
            let phase = (frame.tick + index * 3) % 12
            let color = index.isMultiple(of: 2) ? alert : tint
            switch phase {
            case 0, 3:
                PixelArt.dot(&context, spot.0, spot.1, pixel, color.opacity(0.7))
            case 1, 2:
                for (dx, dy) in [(0, -1), (-1, 0), (1, 0), (0, 1)] {
                    PixelArt.dot(&context, spot.0 + dx, spot.1 + dy, pixel, color)
                }
                PixelArt.dot(&context, spot.0, spot.1, pixel, .white)
            default:
                break
            }
        }
    }

    /// A 3 × 4 "z" rising and fading every two seconds, with a smaller one ahead of it.
    private static func snores(_ context: inout GraphicsContext, _ pixel: CGFloat, _ frame: CritterFrame,
                               _ origin: (column: Int, row: Int)) {
        let path = [(0, 0, 0.95), (0, -1, 0.8), (1, -1, 0.55), (1, -2, 0.3)]
        let (dx, dy, opacity) = path[frame.tick % path.count]
        let x = origin.column + dx
        let y = origin.row + dy
        // The canvas doesn't clip, so anything drifting past the grid is left out.
        let cells = [(0, 0), (1, 0), (2, 0), (1, 1), (0, 2), (0, 3), (1, 3), (2, 3)].map { (x + $0, y + $1, opacity) }
            + [(x + 3, y - 2, opacity * 0.5)]  // the small one that left a moment ago
        for (cx, cy, alpha) in cells where (0..<AgentCritter.columns).contains(cx) && (0..<AgentCritter.rows).contains(cy) {
            PixelArt.dot(&context, cx, cy, pixel, snore.opacity(alpha))
        }
    }
}

/// "Chispa" (Spanish for spark), Isla's mascot for Claude sessions: a round little ember with
/// a flickering flame tuft, big glinting eyes, rosy cheeks and tiny feet. Lit from the top left.
enum ChispaSprite: CritterSprite {
    static let alertAnchor = (column: 12, row: 3)
    static let snoreOrigin = (column: 10, row: 2)
    static let sparkleTint = Color(red: 1, green: 0.62, blue: 0.5)

    private static let palette: [Character: Color] = [
        "H": Palette.claude.mix(with: .white, by: 0.32),
        "B": Palette.claude,
        "S": Palette.claude.mix(with: .black, by: 0.3),
        "F": Palette.claude.mix(with: .black, by: 0.48),
        "y": Color(red: 1, green: 0.93, blue: 0.62),
        "o": Color(red: 1, green: 0.74, blue: 0.33),
        "d": Color(red: 0.75, green: 0.42, blue: 0.24),
        "W": .white,
        "E": Color(red: 0.16, green: 0.09, blue: 0.1),
        "p": Color(red: 1, green: 0.52, blue: 0.5),
    ]

    /// Flame tuft, three rows: the last one overlaps the top of the head.
    private static let flicker = [
        ["....y.....", "...yoy.y..", "....o....."],
        [".....y....", "...yoy....", "....o....."],
    ]
    private static let blaze = [
        ["...y...y..", "..yoyy.o..", "...ooo...."],
        ["....y.y...", "...yyoy...", "...ooo...."],
    ]
    private static let ember = ["..........", "..........", "....d....."]

    private static let head = ["..HHHHBB..", ".HHBBBBBS."]
    private static let eyesOpen = [".HWEBBWES.", ".BEEBBEES."]
    private static let eyesClosed = [".HBBBBBBS.", ".BEEBBEES."]
    private static let eyesHappy = [".HEEBBEES.", ".BBBBBBBS."]
    private static let chin = "..BpBBpS.."
    private static let chinGasp = "..BpSSpS.."
    private static let chinGrin = "..BpEEpS.."
    private static let feet = ["...F..F...", "..F....F.."]

    static func draw(in context: inout GraphicsContext, pixel: CGFloat, frame: CritterFrame) {
        let eyes: [String]
        let chin: String
        let flame: [String]
        switch frame.mood {
        case .working:
            eyes = frame.isBlinking ? eyesClosed : eyesOpen
            chin = Self.chin
            flame = flicker[frame.isStill ? 0 : (frame.tick / 2) % 2]
        case .needsYou:
            eyes = eyesOpen
            chin = chinGasp
            flame = flicker[frame.isStill ? 0 : frame.tick % 2]
        case .celebrating:
            eyes = eyesHappy
            chin = chinGrin
            flame = blaze[frame.isStill ? 0 : (frame.tick / 2) % 2]
        case .sleeping:
            eyes = eyesClosed
            chin = Self.chin
            flame = ember
        }
        // Standing, the feet touch the bottom row; sitting, the body drops onto it.
        let art = head + eyes + [chin] + (frame.isSitting ? [] : [feet[frame.step]])
        let top = frame.isSitting ? 5 : 4 - frame.lift
        let flipped = !frame.facingRight
        PixelArt.draw(art, palette: palette, column: 2, row: top, flipped: flipped, in: &context, pixel: pixel)
        PixelArt.draw(flame, palette: palette, column: 2, row: top - 2, flipped: flipped, in: &context, pixel: pixel)
    }
}

/// "Bit", Isla's mascot for Codex sessions: a small boxy robot with a dark screen for a face,
/// two glowing dot eyes, ear bolts, tiny feet and an antenna light that blinks while it works.
enum BitSprite: CritterSprite {
    static let alertAnchor = (column: 12, row: 3)
    static let snoreOrigin = (column: 10, row: 2)
    static let sparkleTint = Color(red: 0.55, green: 1, blue: 0.85)

    private static let glow = Color(red: 0.58, green: 1, blue: 0.84)
    private static let palette: [Character: Color] = [
        "H": Palette.codex.mix(with: .white, by: 0.4),
        "B": Palette.codex,
        "S": Palette.codex.mix(with: Color(red: 0.3, green: 0.2, blue: 0.75), by: 0.6),
        "F": Palette.codex.mix(with: Color(red: 0.2, green: 0.12, blue: 0.5), by: 0.7),
        "s": Color(red: 0.5, green: 0.53, blue: 0.72),
        "k": Color(red: 0.07, green: 0.09, blue: 0.19),
        "e": glow,
        "m": glow.mix(with: .black, by: 0.3),
        "d": glow.mix(with: .black, by: 0.62),
        "L": glow,
        "A": MoodEffects.alert,
        "P": Color(red: 1, green: 0.55, blue: 0.75),
        "l": Color(red: 0.32, green: 0.35, blue: 0.5),
    ]

    private static let top = "..HHHHHB.."
    private static let bottom = "..BSSSSS.."
    /// Screen rows: eyes, eyes, mouth. Walking, it looks where it's going.
    private static let lookAhead = ["kkkkkk", "kkekke", "kkkmmk"]
    private static let blink = ["kkkkkk", "kkmkkm", "kkkmmk"]
    private static let wide = ["kekkek", "kekkek", "kkmmkk"]
    private static let grin = ["kekkek", "kkkkkk", "kmmmmk"]
    private static let asleep = ["kkkkkk", "kkkkkk", "ddkkdd"]
    private static let feet = ["...F..F...", "..F....F.."]

    static func draw(in context: inout GraphicsContext, pixel: CGFloat, frame: CritterFrame) {
        let face: [String]
        let lamp: Character
        switch frame.mood {
        case .working:
            face = frame.isBlinking ? blink : lookAhead
            lamp = frame.isStill || frame.tick % 10 < 5 ? "L" : "l"
        case .needsYou:
            face = wide
            lamp = frame.isStill || frame.tick % 4 < 2 ? "A" : "l"
        case .celebrating:
            face = grin
            lamp = (["L", "A", "P"] as [Character])[frame.isStill ? 0 : (frame.tick / 2) % 3]
        case .sleeping:
            face = asleep
            lamp = "l"
        }
        let screen = [".H" + face[0] + "S.", "SH" + face[1] + "SS", ".B" + face[2] + "S."]
        let antenna = [".....\(lamp)....", ".....s...."]
        let art = antenna + [top] + screen + [bottom] + (frame.isSitting ? [] : [feet[frame.step]])
        let row = frame.isSitting ? 3 : 2 - frame.lift
        PixelArt.draw(art, palette: palette, column: 2, row: row, flipped: !frame.facingRight, in: &context, pixel: pixel)
    }
}

/// "Mochi", Isla's mascot for any other coding agent: a soft mint rice-cake blob with a two-leaf
/// sprout on top, bean eyes, rosy cheeks and tiny feet. Flat-bottomed and wider at the base, so it
/// reads apart from Chispa's round ember and Bit's box. Lit from the top left.
enum MochiSprite: CritterSprite {
    static let alertAnchor = (column: 12, row: 3)
    static let snoreOrigin = (column: 10, row: 2)
    static let sparkleTint = Color(red: 1, green: 0.66, blue: 0.82)

    private static let palette: [Character: Color] = [
        "H": Palette.other.mix(with: .white, by: 0.4),
        "B": Palette.other,
        "S": Palette.other.mix(with: Color(red: 0.05, green: 0.3, blue: 0.36), by: 0.5),
        "F": Palette.other.mix(with: Color(red: 0.03, green: 0.2, blue: 0.24), by: 0.72),
        "G": Color(red: 0.62, green: 0.93, blue: 0.36),
        "g": Color(red: 0.36, green: 0.7, blue: 0.24),
        "s": Color(red: 0.3, green: 0.58, blue: 0.24),
        "P": Color(red: 1, green: 0.6, blue: 0.78),
        "y": Color(red: 1, green: 0.93, blue: 0.55),
        "E": Color(red: 0.06, green: 0.13, blue: 0.14),
        "W": .white,
        "p": Color(red: 1, green: 0.56, blue: 0.62),
        "m": Palette.other.mix(with: Color(red: 0.03, green: 0.15, blue: 0.15), by: 0.75),
    ]

    /// Sprout, three rows: the last one overlaps the top of the head, where the stem is planted.
    /// It sways while walking, stands up when calling you, blooms when celebrating, flops when asleep.
    private static let sway = [
        ["...GG.....", "....Gg.GG.", ".....sGg.."],
        ["..GG......", "...Gg..GG.", ".....sGg.."],
    ]
    private static let perked = [
        ["....G.G...", "....GsG...", ".....s...."],
        ["...G...G..", "....GsG...", ".....s...."],
    ]
    private static let bloom = [
        ["....P.....", "...PyP.GG.", ".....sGg.."],
        ["....W.....", "...PyP.GG.", ".....sGg.."],
    ]
    private static let droop = ["..........", "...gG.....", "..g..sGg.."]

    private static let top = "..HHHHBB.."
    private static let eyesOpen = [".HWEBBWES.", "HBEEBBEEBS"]
    private static let eyesClosed = [".HBBBBBBS.", "HBEEBBEEBS"]
    private static let eyesHappy = [".HEEBBEES.", "HBBBBBBBBS"]
    private static let mouth = "BpBBmmBBpS"
    private static let mouthOpen = "BpBBEEBBpS"
    private static let mouthShut = "BpBBBBBBpS"
    /// Flat bottom; when celebrating the tongue peeks out of the open mouth.
    private static let base = ".SSSSSSSS."
    private static let baseTongue = ".SSSppSSS."
    private static let feet = ["..F....F..", ".F......F."]

    static func draw(in context: inout GraphicsContext, pixel: CGFloat, frame: CritterFrame) {
        let face: [String]
        let sprout: [String]
        let beat = frame.isStill ? 0 : (frame.tick / 3) % 2
        switch frame.mood {
        case .working:
            face = (frame.isBlinking ? eyesClosed : eyesOpen) + [mouth, base]
            sprout = sway[beat]
        case .needsYou:
            face = eyesOpen + [mouthOpen, base]
            sprout = perked[frame.isStill ? 0 : min(frame.lift, 1)]
        case .celebrating:
            face = eyesHappy + [mouthOpen, baseTongue]
            sprout = bloom[beat]
        case .sleeping:
            face = eyesClosed + [mouthShut, base]
            sprout = droop
        }
        // Standing, the feet touch the bottom row; sitting, the body drops onto it.
        let art = [top] + face + (frame.isSitting ? [] : [feet[frame.step]])
        let row = frame.isSitting ? 5 : 4 - frame.lift
        let flipped = !frame.facingRight
        PixelArt.draw(art, palette: palette, column: 2, row: row, flipped: flipped, in: &context, pixel: pixel)
        PixelArt.draw(sprout, palette: palette, column: 2, row: row - 2, flipped: flipped, in: &context, pixel: pixel)
    }
}
