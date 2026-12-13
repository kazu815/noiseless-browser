import SwiftUI

/// Vector reproduction of the ClassRoom frame (originally a 1179x819
/// screenshot). Everything is drawn with SwiftUI shapes, SF Symbols and
/// text in the 1179x819 reference coordinate space, so it stays sharp at
/// any iPad resolution. Positions scale independently on X/Y (the frame
/// always touches every screen edge, no letterbox); glyph, icon and font
/// sizes use the smaller of the two scales so nothing is distorted when
/// the screen aspect ratio differs from the reference. Purely decorative:
/// the caller overlays the editable fields and tap targets and disables
/// hit testing on this view. The editable title/name areas are left
/// blank here (the blue name button is drawn, its text is overlaid).
struct ClassroomFrameView: View {
    let size: CGSize

    private let refW: CGFloat = 1179
    private let refH: CGFloat = 819
    private var sx: CGFloat { size.width / refW }
    private var sy: CGFloat { size.height / refH }
    private var s: CGFloat { min(sx, sy) }

    // Colors sampled from the original screenshot.
    private let canvasBG = Color(red: 245.0 / 255.0, green: 245.0 / 255.0, blue: 245.0 / 255.0)
    private let barBG = Color(red: 239.0 / 255.0, green: 239.0 / 255.0, blue: 239.0 / 255.0)
    private let ink = Color(red: 70.0 / 255.0, green: 70.0 / 255.0, blue: 75.0 / 255.0)
    private let gray = Color(red: 150.0 / 255.0, green: 150.0 / 255.0, blue: 155.0 / 255.0)
    private let lightGray = Color(red: 195.0 / 255.0, green: 195.0 / 255.0, blue: 198.0 / 255.0)
    private let lineGray = Color(red: 205.0 / 255.0, green: 205.0 / 255.0, blue: 208.0 / 255.0)
    private let redLine = Color(red: 185.0 / 255.0, green: 65.0 / 255.0, blue: 65.0 / 255.0)
    private let blue = Color(red: 36.0 / 255.0, green: 130.0 / 255.0, blue: 255.0 / 255.0)
    private let circleBlue = Color(red: 80.0 / 255.0, green: 165.0 / 255.0, blue: 235.0 / 255.0)
    private let badgeRed = Color(red: 248.0 / 255.0, green: 62.0 / 255.0, blue: 53.0 / 255.0)
    private let salmon = Color(red: 240.0 / 255.0, green: 110.0 / 255.0, blue: 100.0 / 255.0)

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Backgrounds: toolbar band, right sidebar, bottom strip.
            // The canvas area (x 0-1137, y 86-799) must stay transparent:
            // this frame is layered in front of the pasted image and the
            // drawing, so an opaque full-screen rect here would paint
            // over both. The three rects below plus the canvas itself
            // (same 245 gray) cover the whole screen with no gap.
            rect(0, 0, refW, 86, barBG)                 // status + toolbar
            rect(1137, 86, 42, 713, barBG)              // right sidebar
            rect(0, 799, refW, 20, canvasBG)            // bottom strip
            rect(0, 84, refW, 2, redLine)               // red rule under toolbar
            rect(1136, 86, 1, 713, lineGray)            // sidebar left edge
            rect(0, 799, refW, 1, lineGray)             // bottom rule

            statusBar
            toolbarLeft
            toolbarTools
            toolbarRight
            blueNameButton
            sidebar
            pageNav
            homeIndicator
        }
        .frame(width: size.width, height: size.height)
    }

    // MARK: - Status bar (live clock, as in the original)

    private var statusBar: some View {
        TimelineView(.periodic(from: .now, by: 20)) { context in
            ZStack(alignment: .topLeading) {
                HStack(spacing: 10 * s) {
                    Text(Self.timeText(for: context.date))
                        .font(.system(size: 14.5 * s, weight: .semibold))
                    Text(Self.dateText(for: context.date))
                        .font(.system(size: 14.5 * s))
                    Text("ClassRoom")
                        .font(.system(size: 14.5 * s, weight: .bold))
                }
                .foregroundColor(.black)
                .fixedSize()
                .offset(x: 17 * sx, y: 5 * sy)

                // Orientation-lock glyph: ring with a small padlock.
                ZStack {
                    Circle().stroke(Color.black, lineWidth: 1.4 * s)
                        .frame(width: 13 * s, height: 13 * s)
                    RoundedRectangle(cornerRadius: 1 * s)
                        .fill(Color.black)
                        .frame(width: 5 * s, height: 4.5 * s)
                        .offset(y: 1.5 * s)
                    Path { p in
                        p.addArc(center: CGPoint(x: 0, y: -0.5 * s), radius: 2.2 * s,
                                 startAngle: .degrees(180), endAngle: .degrees(0),
                                 clockwise: false)
                    }
                    .stroke(Color.black, lineWidth: 1.2 * s)
                }
                .position(x: 1102 * sx, y: 15.5 * sy)

                Image(systemName: "wifi")
                    .font(.system(size: 13 * s, weight: .semibold))
                    .foregroundColor(.black)
                    .position(x: 1121 * sx, y: 15.5 * sy)

                // Battery pill with percentage, as in the original.
                ZStack {
                    RoundedRectangle(cornerRadius: 4 * s)
                        .fill(Color.black)
                        .frame(width: 29 * s, height: 14 * s)
                    Text("100")
                        .font(.system(size: 9.5 * s, weight: .bold))
                        .foregroundColor(.white)
                    RoundedRectangle(cornerRadius: 1.5 * s)
                        .fill(Color.black)
                        .frame(width: 2.5 * s, height: 6 * s)
                        .offset(x: 16 * s)
                }
                .position(x: 1149 * sx, y: 15.5 * sy)
            }
        }
    }

    private static func timeText(for date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "H:mm"
        return f.string(from: date)
    }

    private static func dateText(for date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "M月d日(E)"
        return f.string(from: date)
    }

    // MARK: - Toolbar left: close / plus / divider (title is overlaid)

    private var toolbarLeft: some View {
        ZStack(alignment: .topLeading) {
            chevron(cx: 13, cy: 47, w: 8, h: 13, pointingLeft: true, color: ink, width: 1.6)
            folderIcon(cx: 33, cy: 47)
            label("閉じる", cx: 27, cy: 70, size: 11.5, color: ink)

            // Plus
            Path { p in
                p.move(to: pt(66, 57)); p.addLine(to: pt(88, 57))
                p.move(to: pt(77, 46)); p.addLine(to: pt(77, 68))
            }
            .stroke(ink, lineWidth: 1.6 * s)

            rect(109, 37, 1, 42, lineGray)
        }
    }

    private func folderIcon(cx: CGFloat, cy: CGFloat) -> some View {
        // Folder outline with its tab, ~21x17 in reference units.
        Path { p in
            p.move(to: pt(cx - 10, cy - 4))
            p.addLine(to: pt(cx - 10, cy + 8))
            p.addLine(to: pt(cx + 10, cy + 8))
            p.addLine(to: pt(cx + 10, cy - 6))
            p.addLine(to: pt(cx - 1, cy - 6))
            p.addLine(to: pt(cx - 4, cy - 9))
            p.addLine(to: pt(cx - 10, cy - 9))
            p.closeSubpath()
        }
        .stroke(ink, style: StrokeStyle(lineWidth: 1.4 * s, lineJoin: .round))
    }

    // MARK: - Toolbar center tools

    private var toolbarTools: some View {
        ZStack(alignment: .topLeading) {
            toolLabel("見る", cx: 444)
            toolLabel("指す", cx: 495)
            toolLabel("書く", cx: 544, bold: true)
            toolLabel("消す", cx: 594)
            toolLabel("選ぶ", cx: 644)
            toolLabel("文字", cx: 693)
            toolLabel("動かす", cx: 743)

            viewIcon(cx: 444, cy: 51)
            pointerIcon(cx: 495, cy: 51)
            penIcon(cx: 544, cy: 51)
            eraserIcon(cx: 594, cy: 51)
            selectIcon(cx: 644, cy: 51)
            label("T", cx: 693, cy: 51, size: 21, weight: .light, color: ink)
            moveIcon(cx: 743, cy: 51)

            // Selection underline under 「書く」.
            rect(528, 77, 33, 2.5, ink)
        }
    }

    private func toolLabel(_ text: String, cx: CGFloat, bold: Bool = false) -> some View {
        label(text, cx: cx, cy: 70, size: 11.5, weight: bold ? .semibold : .regular, color: ink)
    }

    /// 見る: page outline with an eye (and lashes) at its lower right.
    private func viewIcon(cx: CGFloat, cy: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Path { p in
                p.move(to: pt(cx - 9, cy + 9))
                p.addLine(to: pt(cx - 9, cy - 9))
                p.addLine(to: pt(cx + 7, cy - 9))
                p.addLine(to: pt(cx + 7, cy - 1))
            }
            .stroke(ink, style: StrokeStyle(lineWidth: 1.4 * s, lineJoin: .round))
            // Eye: lower arc plus three lashes.
            Path { p in
                p.addArc(center: pt(cx + 1, cy + 1), radius: 8 * s,
                         startAngle: .degrees(15), endAngle: .degrees(165),
                         clockwise: false)
            }
            .stroke(ink, lineWidth: 1.4 * s)
            Path { p in
                for dx: CGFloat in [-5, 0, 5] {
                    p.move(to: pt(cx + 1 + dx * 0.8, cy + 8))
                    p.addLine(to: pt(cx + 1 + dx, cy + 11))
                }
            }
            .stroke(ink, lineWidth: 1.3 * s)
        }
    }

    /// 指す: pointer stick held diagonally, tip at lower left.
    private func pointerIcon(cx: CGFloat, cy: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Path { p in
                p.move(to: pt(cx + 3, cy - 4))
                p.addLine(to: pt(cx + 10, cy - 11))
            }
            .stroke(ink, lineWidth: 1.8 * s)
            RoundedRectangle(cornerRadius: 3 * s)
                .stroke(ink, lineWidth: 1.4 * s)
                .frame(width: 7 * s, height: 15 * s)
                .rotationEffect(.degrees(45))
                .position(x: (cx - 3) * sx, y: (cy + 3) * sy)
            Path { p in
                p.move(to: pt(cx - 6, cy + 6))
                p.addLine(to: pt(cx - 9, cy + 10))
            }
            .stroke(ink, lineWidth: 1.4 * s)
        }
    }

    /// 書く: solid pencil, tip at lower left.
    private func penIcon(cx: CGFloat, cy: CGFloat) -> some View {
        Path { p in
            p.move(to: pt(cx - 10, cy + 10))
            p.addLine(to: pt(cx - 7, cy + 1))
            p.addLine(to: pt(cx + 6, cy - 12))
            p.addLine(to: pt(cx + 11, cy - 7))
            p.addLine(to: pt(cx - 2, cy + 6))
            p.closeSubpath()
        }
        .fill(Color.black.opacity(0.85))
    }

    /// 消す: tilted eraser outline.
    private func eraserIcon(cx: CGFloat, cy: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Path { p in
                p.move(to: pt(cx, cy - 11))
                p.addLine(to: pt(cx + 9, cy - 2))
                p.addLine(to: pt(cx + 1, cy + 9))
                p.addLine(to: pt(cx - 8, cy + 9))
                p.addLine(to: pt(cx - 9, cy + 3))
                p.closeSubpath()
            }
            .stroke(ink, style: StrokeStyle(lineWidth: 1.4 * s, lineJoin: .round))
            Path { p in
                p.move(to: pt(cx - 8, cy + 3))
                p.addLine(to: pt(cx + 1, cy + 9))
            }
            .stroke(ink, lineWidth: 1.2 * s)
        }
    }

    /// 選ぶ: dashed lasso with a red square at upper right.
    private func selectIcon(cx: CGFloat, cy: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Circle()
                .stroke(ink, style: StrokeStyle(lineWidth: 1.3 * s, dash: [3 * s, 3 * s]))
                .frame(width: 17 * s, height: 17 * s)
                .position(x: (cx - 1) * sx, y: cy * sy)
            Circle()
                .stroke(ink, lineWidth: 1.3 * s)
                .frame(width: 6 * s, height: 6 * s)
                .position(x: (cx - 6) * sx, y: (cy + 8) * sy)
            rect(cx + 3, cy - 12, 8, 8, badgeRed)
        }
    }

    /// 動かす: overlapping cards with a pointing hand.
    private func moveIcon(cx: CGFloat, cy: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 1.5 * s)
                .stroke(ink, lineWidth: 1.3 * s)
                .frame(width: 13 * s, height: 9 * s)
                .position(x: (cx + 3) * sx, y: (cy - 6) * sy)
            RoundedRectangle(cornerRadius: 1.5 * s)
                .stroke(ink, lineWidth: 1.3 * s)
                .frame(width: 13 * s, height: 9 * s)
                .position(x: (cx - 4) * sx, y: (cy - 1) * sy)
            Image(systemName: "hand.point.up.left")
                .font(.system(size: 13 * s, weight: .light))
                .foregroundColor(ink)
                .position(x: (cx + 5) * sx, y: (cy + 6) * sy)
        }
    }

    // MARK: - Toolbar right: undo / redo / people / menu / expand

    private var toolbarRight: some View {
        ZStack(alignment: .topLeading) {
            rect(930, 37, 1, 42, lineGray)

            Image(systemName: "arrowshape.turn.up.left")
                .font(.system(size: 19 * s, weight: .light))
                .foregroundColor(gray)
                .position(x: 956 * sx, y: 50 * sy)
            label("取り消し", cx: 956, cy: 70, size: 11, color: gray)

            Image(systemName: "arrowshape.turn.up.right")
                .font(.system(size: 19 * s, weight: .light))
                .foregroundColor(gray)
                .position(x: 1006 * sx, y: 50 * sy)
            label("やり直し", cx: 1006, cy: 70, size: 11, color: gray)

            peopleIcon(cx: 1056, cy: 58)

            // Hamburger
            Path { p in
                for dy: CGFloat in [-7, 0, 7] {
                    p.move(to: pt(1098, 58 + dy))
                    p.addLine(to: pt(1115, 58 + dy))
                }
            }
            .stroke(ink, lineWidth: 1.8 * s)

            Image(systemName: "arrow.up.right.and.arrow.down.left")
                .font(.system(size: 16 * s, weight: .regular))
                .foregroundColor(ink)
                .position(x: 1156 * sx, y: 57 * sy)
        }
    }

    /// Two people: filled silhouette in front, outline behind.
    private func peopleIcon(cx: CGFloat, cy: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Circle().fill(ink)
                .frame(width: 9 * s, height: 9 * s)
                .position(x: (cx - 6) * sx, y: (cy - 6) * sy)
            Path { p in
                p.addArc(center: pt(cx - 6, cy + 10), radius: 8 * s,
                         startAngle: .degrees(180), endAngle: .degrees(0),
                         clockwise: false)
                p.closeSubpath()
            }
            .fill(ink)
            Circle().stroke(ink, lineWidth: 1.4 * s)
                .frame(width: 9 * s, height: 9 * s)
                .position(x: (cx + 6) * sx, y: (cy - 6) * sy)
            Path { p in
                p.addArc(center: pt(cx + 6, cy + 10), radius: 8 * s,
                         startAngle: .degrees(180), endAngle: .degrees(0),
                         clockwise: false)
            }
            .stroke(ink, lineWidth: 1.4 * s)
        }
    }

    // MARK: - Blue name button (text field overlaid by the caller)

    private var blueNameButton: some View {
        RoundedRectangle(cornerRadius: 3 * s)
            .fill(blue)
            .frame(width: 150 * sx, height: 28 * sy)
            .shadow(color: Color.black.opacity(0.18), radius: 3 * s, y: 1.5 * s)
            .offset(x: 978 * sx, y: 96 * sy)
    }

    // MARK: - Right sidebar

    private var sidebar: some View {
        ZStack(alignment: .topLeading) {
            // Blue circle in a rounded square.
            RoundedRectangle(cornerRadius: 5 * s)
                .stroke(circleBlue.opacity(0.75), lineWidth: 1.4 * s)
                .frame(width: 35 * sx, height: 37 * sy)
                .offset(x: 1140 * sx, y: 104 * sy)
            Circle()
                .stroke(circleBlue, lineWidth: 2.6 * s)
                .frame(width: 23 * s, height: 23 * s)
                .position(x: 1157.5 * sx, y: 122.5 * sy)

            // Red question mark in a rounded square.
            RoundedRectangle(cornerRadius: 5 * s)
                .stroke(salmon.opacity(0.8), lineWidth: 1.4 * s)
                .frame(width: 35 * sx, height: 36 * sy)
                .offset(x: 1140 * sx, y: 156 * sy)
            label("?", cx: 1157.5, cy: 174, size: 25, weight: .medium, color: salmon)

            // みんな: 2x2 grid, lower-right cell crossed out.
            gridIcon(cx: 1157, cy: 220)
            label("みんな", cx: 1157, cy: 240, size: 8.5, color: gray)
            rect(1143, 254, 29, 1, lineGray)

            // Single participant.
            Circle().stroke(gray, lineWidth: 1.3 * s)
                .frame(width: 9 * s, height: 9 * s)
                .position(x: 1157 * sx, y: 279 * sy)
            Path { p in
                p.addArc(center: pt(1157, 292), radius: 7 * s,
                         startAngle: .degrees(180), endAngle: .degrees(0),
                         clockwise: false)
            }
            .stroke(gray, lineWidth: 1.3 * s)
            label("1", cx: 1157, cy: 302, size: 10, color: gray)

            // Refresh near the bottom.
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 21 * s, weight: .light))
                .foregroundColor(lightGray)
                .position(x: 1158 * sx, y: 740 * sy)

            // Pull-out tab with a red chevron, attached to the sidebar edge.
            RoundedRectangle(cornerRadius: 5 * s)
                .fill(canvasBG)
                .frame(width: 32 * sx, height: 36 * sy)
                .offset(x: 1136 * sx, y: 758 * sy)
            RoundedRectangle(cornerRadius: 5 * s)
                .stroke(lineGray, lineWidth: 1.2 * s)
                .frame(width: 32 * sx, height: 36 * sy)
                .offset(x: 1136 * sx, y: 758 * sy)
            chevron(cx: 1152, cy: 776, w: 9, h: 15, pointingLeft: true,
                    color: redLine, width: 2)
        }
    }

    private func gridIcon(cx: CGFloat, cy: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<2, id: \.self) { row in
                ForEach(0..<2, id: \.self) { col in
                    RoundedRectangle(cornerRadius: 1.5 * s)
                        .stroke(gray, lineWidth: 1.2 * s)
                        .frame(width: 8 * s, height: 8 * s)
                        .position(x: (cx - 5 + CGFloat(col) * 10) * sx,
                                  y: (cy - 5 + CGFloat(row) * 10) * sy)
                }
            }
            // Diagonal slash across the lower-right cell.
            Path { p in
                p.move(to: pt(cx + 1, cy + 9))
                p.addLine(to: pt(cx + 9, cy + 1))
            }
            .stroke(gray, lineWidth: 1.2 * s)
        }
    }

    // MARK: - Bottom page navigation

    private var pageNav: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5 * s)
                .fill(Color(red: 248.0 / 255.0, green: 248.0 / 255.0, blue: 248.0 / 255.0))
                .frame(width: 201 * sx, height: 34 * sy)
                .offset(x: 18 * sx, y: 767 * sy)
            RoundedRectangle(cornerRadius: 5 * s)
                .stroke(lightGray, lineWidth: 1.2 * s)
                .frame(width: 201 * sx, height: 34 * sy)
                .offset(x: 18 * sx, y: 767 * sy)
            // Square off the bottom corners where it meets the bottom rule.
            rect(18, 796, 201, 3, Color(red: 248.0 / 255.0, green: 248.0 / 255.0, blue: 248.0 / 255.0))

            rect(68, 774, 1, 25, lineGray)
            rect(148, 774, 1, 25, lineGray)

            chevron(cx: 42, cy: 784, w: 9, h: 16, pointingLeft: true, color: ink, width: 1.8)
            label("9/9", cx: 108, cy: 784, size: 13, color: ink)
            chevron(cx: 161, cy: 784, w: 9, h: 16, pointingLeft: false, color: gray, width: 1.8)
            label("ページ", cx: 196, cy: 784, size: 11, color: ink)

            // Red info badge overlapping the top edge.
            Circle().fill(badgeRed)
                .frame(width: 19 * s, height: 19 * s)
                .position(x: 58 * sx, y: 766 * sy)
            label("i", cx: 58, cy: 766, size: 13, weight: .bold, color: .white)
        }
    }

    /// Curved home-indicator stroke in the bottom-right corner.
    private var homeIndicator: some View {
        Path { p in
            let center = CGPoint(x: 1174, y: 814)
            let radius: CGFloat = 22
            for i in 0...16 {
                let angle = CGFloat.pi + (CGFloat.pi / 2) * CGFloat(i) / 16
                let point = CGPoint(x: (center.x + radius * cos(angle)) * sx,
                                    y: (center.y + radius * sin(angle)) * sy)
                if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
            }
        }
        .stroke(Color.black, style: StrokeStyle(lineWidth: 5 * s, lineCap: .round))
    }

    // MARK: - Helpers (reference-space coordinates)

    private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x * sx, y: y * sy)
    }

    private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                      _ color: Color) -> some View {
        Rectangle()
            .fill(color)
            .frame(width: w * sx, height: h * sy)
            .offset(x: x * sx, y: y * sy)
    }

    private func label(_ text: String, cx: CGFloat, cy: CGFloat, size: CGFloat,
                       weight: Font.Weight = .regular, color: Color) -> some View {
        Text(text)
            .font(.system(size: size * s, weight: weight))
            .foregroundColor(color)
            .fixedSize()
            .position(x: cx * sx, y: cy * sy)
    }

    private func chevron(cx: CGFloat, cy: CGFloat, w: CGFloat, h: CGFloat,
                         pointingLeft: Bool, color: Color, width: CGFloat) -> some View {
        let tipX = pointingLeft ? cx - w / 2 : cx + w / 2
        let backX = pointingLeft ? cx + w / 2 : cx - w / 2
        return Path { p in
            p.move(to: pt(backX, cy - h / 2))
            p.addLine(to: pt(tipX, cy))
            p.addLine(to: pt(backX, cy + h / 2))
        }
        .stroke(color, style: StrokeStyle(lineWidth: width * s, lineCap: .round, lineJoin: .round))
    }
}
