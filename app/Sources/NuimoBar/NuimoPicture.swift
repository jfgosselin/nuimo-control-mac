import SwiftUI

/// The parts of the Nuimo that can be given an action, as areas of the drawing.
enum NuimoPart: String, CaseIterable, Identifiable {
    case ring, sensor, top, left, right, bottom, swipe, centre

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ring: return "Ring"
        case .sensor: return "Hover and waves"
        case .top: return "Top edge"
        case .left: return "Left edge"
        case .right: return "Right edge"
        case .bottom: return "Bottom edge"
        case .swipe: return "Swipes"
        case .centre: return "Press"
        }
    }

    var gestures: [Gesture] {
        switch self {
        case .ring: return []
        case .sensor: return [.flyLeft, .flyRight, .wave]
        case .top: return [.touchTop, .longTouchTop]
        case .left: return [.touchLeft, .longTouchLeft]
        case .right: return [.touchRight, .longTouchRight]
        case .bottom: return [.touchBottom, .longTouchBottom]
        case .swipe: return [.swipeLeft, .swipeRight, .swipeUp, .swipeDown]
        case .centre: return [.press, .longPress]
        }
    }

    /// Everything assigned to this part, for its label.
    func summary(in profile: Profile) -> String {
        // Firmware 2.5.0 keeps this edge for itself and never reports a tap on it.
        if self == .top { return "Hover on / off" }
        var names: [String] = []
        if self == .ring, profile.dial.kind != .none { names.append(profile.dial.kind.label) }
        if self == .sensor, profile.hover.kind != .none { names.append(profile.hover.kind.label) }
        for action in gestures.map(profile.action(for:)) where action.kind != .none {
            if !names.contains(action.summary) { names.append(action.summary) }
        }
        return names.isEmpty ? "Nothing" : names.joined(separator: ", ")
    }

    /// Used for both the highlight and hit testing. Fill with the even-odd rule.
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let face = outer * NuimoPicture.faceRatio
        func circle(_ r: CGFloat) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r) }
        func ring(_ inside: CGFloat, _ outside: CGFloat) -> Path {
            Path { $0.addEllipse(in: circle(outside)); $0.addEllipse(in: circle(inside)) }
        }
        func edge(_ degrees: Double) -> Path {
            Path {
                $0.addArc(center: c, radius: face, startAngle: .degrees(degrees - 45), endAngle: .degrees(degrees + 45), clockwise: false)
                $0.addArc(center: c, radius: face * 0.72, startAngle: .degrees(degrees + 45), endAngle: .degrees(degrees - 45), clockwise: true)
                $0.closeSubpath()
            }
        }
        switch self {
        case .ring: return ring(face, outer)
        case .sensor: return Path(roundedRect: NuimoPicture.slot(in: rect).insetBy(dx: -face * 0.05, dy: -face * 0.05),
                                  cornerRadius: face * 0.09)
        case .right: return edge(0)
        case .bottom: return edge(90)
        case .left: return edge(180)
        case .top: return edge(270)
        case .swipe: return ring(face * 0.4, face * 0.72)
        case .centre: return Path(ellipseIn: circle(face * 0.4))
        }
    }

    /// `sensor` comes before the areas it overlaps.
    static func at(_ point: CGPoint, in rect: CGRect) -> NuimoPart? {
        allCases.first { $0.path(in: rect).contains(point, eoFill: true) }
    }
}

/// The Nuimo from above: bevelled aluminium ring, touch face with the sensor
/// slot and the LEDs shining through. Proportions are measured from a photo.
struct NuimoPicture: View {
    static let faceRatio: CGFloat = 0.75

    let model: String?
    let selection: NuimoPart?
    let hovered: NuimoPart?

    static func slot(in rect: CGRect) -> CGRect {
        let face = min(rect.width, rect.height) / 2 * faceRatio
        return CGRect(x: rect.midX - face * 0.04, y: rect.midY - face * 0.8, width: face * 0.08, height: face * 0.26)
    }

    private struct Finish {
        let metal: Color, shade: Color, shine: Color, face: Color, faceShade: Color, led: Color
    }

    private var finish: Finish {
        let black = Color(white: 0.09), blackShade = Color(white: 0.04)
        switch model {
        case "Black":
            return Finish(metal: Color(white: 0.24), shade: Color(white: 0.12), shine: Color(white: 0.46),
                          face: black, faceShade: blackShade, led: .white)
        case "Gold":
            return Finish(metal: Color(red: 0.80, green: 0.66, blue: 0.42), shade: Color(red: 0.56, green: 0.43, blue: 0.23),
                          shine: Color(red: 0.97, green: 0.88, blue: 0.68), face: black, faceShade: blackShade, led: .white)
        default:
            return Finish(metal: Color(white: 0.74), shade: Color(white: 0.62), shine: Color(white: 0.96),
                          face: Color(red: 0.89, green: 0.89, blue: 0.91), faceShade: Color(red: 0.79, green: 0.79, blue: 0.82), led: .white)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let rect = CGRect(origin: .zero, size: geo.size)
            let size = min(geo.size.width, geo.size.height)
            let face = size * Self.faceRatio
            let f = finish
            ZStack {
                // Side wall, just visible around the bevel, on the table's shadow.
                Circle().fill(LinearGradient(colors: [f.metal, f.shade], startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.7), radius: size * 0.07, x: size * 0.04, y: size * 0.05)
                // Bevel: turned aluminium catches the light in opposite pairs.
                Circle().inset(by: size * 0.012)
                    .fill(AngularGradient(colors: [f.metal, f.shade, f.metal, f.shine, f.metal, f.shade, f.metal, f.shine, f.metal],
                                          center: .center, angle: .degrees(75)))
                    .overlay(Circle().inset(by: size * 0.012).strokeBorder(f.shine.opacity(0.7), lineWidth: 0.75))
                    .overlay(turningMarks(size: size))
                // The ring's polished inner lip, then the gap it turns in.
                Circle().fill(LinearGradient(colors: [f.shade, f.shine], startPoint: .top, endPoint: .bottom))
                    .frame(width: face + size * 0.014, height: face + size * 0.014)
                Circle().fill(Color(white: 0.05)).frame(width: face, height: face)
                Circle().fill(LinearGradient(colors: [f.face, f.faceShade], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: face - size * 0.012, height: face - size * 0.012)
                leds(face: face, colour: f.led)
                let slot = Self.slot(in: rect)
                Capsule().fill(LinearGradient(colors: [.black, Color(white: 0.13)], startPoint: .top, endPoint: .bottom))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                    .frame(width: slot.width, height: slot.height)
                    .position(x: slot.midX, y: slot.midY)

                if let hovered, hovered != selection { highlight(hovered, rect, strength: 0.14) }
                if let selection { highlight(selection, rect, strength: 0.28) }
                if selection == .swipe || hovered == .swipe { chevrons(face: face) }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }

    private func highlight(_ part: NuimoPart, _ rect: CGRect, strength: Double) -> some View {
        part.path(in: rect).fill(Style.accent.opacity(strength), style: FillStyle(eoFill: true))
            .overlay(part.path(in: rect).stroke(Style.accent.opacity(strength * 2.5), lineWidth: 1.5))
    }

    /// Faint concentric lines left by the lathe.
    private func turningMarks(size: CGFloat) -> some View {
        ZStack {
            ForEach(0..<14, id: \.self) { i in
                Circle().inset(by: size * (0.018 + 0.0072 * CGFloat(i)))
                    .stroke(i.isMultiple(of: 2) ? Color.white.opacity(0.10) : Color.black.opacity(0.05), lineWidth: 0.5)
            }
        }
    }

    private func leds(face: CGFloat, colour: Color) -> some View {
        let pitch = face * 0.36 / 8
        return Canvas { context, size in
            context.addFilter(.shadow(color: colour, radius: pitch * 0.45))
            context.addFilter(.shadow(color: Color(red: 0.55, green: 0.6, blue: 1).opacity(0.9), radius: pitch * 0.3))
            for (i, lit) in LEDMatrix.hello.bits.enumerated() where lit {
                let d = pitch * 0.52
                let x = size.width / 2 + CGFloat(i % 9 - 4) * pitch, y = size.height / 2 + CGFloat(i / 9 - 4) * pitch
                context.fill(Path(ellipseIn: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)), with: .color(colour))
            }
        }
        .frame(width: face * 0.5, height: face * 0.5)
    }

    private func chevrons(face: CGFloat) -> some View {
        ForEach(Array(["right", "down", "left", "up"].enumerated()), id: \.offset) { i, name in
            let angle = Double(i) * .pi / 2
            Image(systemName: "chevron.\(name)")
                .font(.system(size: face * 0.055, weight: .bold))
                .foregroundStyle(Style.accent)
                .offset(x: cos(angle) * face * 0.235, y: sin(angle) * face * 0.235)
        }
    }
}

/// The drawing with a marker and a labelled button on each part, in the manner
/// of Logi Options+. Clicking the drawing works too.
struct NuimoMap: View {
    let profile: Profile
    let model: String?
    @Binding var selection: NuimoPart?
    @State private var hovered: NuimoPart?

    /// Marker position from the centre, in radii, and the side its label is on.
    /// Rows on one side are far enough apart for the labels not to touch.
    static func marker(_ part: NuimoPart) -> (x: CGFloat, y: CGFloat, labelOnLeft: Bool) {
        switch part {
        case .top: return (-0.37, -0.53, true)
        case .left: return (-0.645, -0.03, true)
        case .swipe: return (-0.2, 0.38, true)
        case .ring: return (0.42, -0.77, false)
        case .sensor: return (0, -0.5, false)
        case .right: return (0.64, -0.12, false)
        case .centre: return (0.04, 0.12, false)
        case .bottom: return (0, 0.645, false)
        }
    }

    private static let labelWidth: CGFloat = 176

    var body: some View {
        GeometryReader { geo in
            let radius = min(geo.size.height - 24, geo.size.width - 230, 460) / 2
            let centre = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let rect = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
            ZStack {
                NuimoPicture(model: model, selection: selection, hovered: hovered)
                    .contentShape(Circle())
                    .onContinuousHover { phase in
                        if case .active(let p) = phase { hovered = NuimoPart.at(p, in: rect) } else { hovered = nil }
                    }
                    .onTapGesture { p in if let part = NuimoPart.at(p, in: rect) { selection = part } }
                    .frame(width: rect.width, height: rect.height)
                    .position(centre)
                ForEach(NuimoPart.allCases) { part in
                    let m = Self.marker(part)
                    let x = centre.x + m.x * radius, y = centre.y + m.y * radius
                    ring(part).position(x: x, y: y)
                    label(part)
                        .frame(width: Self.labelWidth, alignment: m.labelOnLeft ? .trailing : .leading)
                        .position(x: x + (m.labelOnLeft ? -1 : 1) * (Self.labelWidth / 2 + 18), y: y)
                }
            }
        }
    }

    private func ring(_ part: NuimoPart) -> some View {
        Circle().strokeBorder(part == selection ? Style.accent : .white, lineWidth: 2)
            .background(Circle().fill(.black.opacity(0.35)))
            .frame(width: 15, height: 15)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func label(_ part: NuimoPart) -> some View {
        let isSelected = part == selection, shape = RoundedRectangle(cornerRadius: 4)
        let summary = part.summary(in: profile)
        return Button { selection = part } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(summary).font(Style.font(13, .bold)).foregroundStyle(.white)
                Text(part.title).font(Style.font(10.5, .medium)).foregroundStyle(.white.opacity(0.65))
            }
            .lineLimit(1)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(shape.fill(.black))
            .overlay(shape.strokeBorder(isSelected || part == hovered ? Style.accent : .white.opacity(0.16),
                                        lineWidth: isSelected ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = part } else if hovered == part { hovered = nil }
        }
        .help(summary)
        .accessibilityLabel("\(part.title): \(summary)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
