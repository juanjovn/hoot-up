import SwiftUI
import HootUpKit

struct Sky: View {
    enum Layout { case main, settings, welcome }
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    let checking: Bool
    @State private var lifted = false
    @Binding var inverted: Bool
    var layout: Layout = .main
    private var compact: Bool { layout != .main }
    @State private var hovering = false
    private var dark: Bool { scheme == .dark }
    private var cloud: Color { dark ? Color(red: 0.28, green: 0.23, blue: 0.44) : .white }
    private var colors: [Color] {
        if dark {
            return [Color(red: 0.10, green: 0.08, blue: 0.24), Color(red: 0.29, green: 0.23, blue: 0.51),
                    Color(red: 0.52, green: 0.33, blue: 0.48)]
        }
        return [Color(red: 0.69, green: 0.69, blue: 1), Color(red: 0.85, green: 0.83, blue: 1),
                Color(red: 1, green: 0.90, blue: 0.78)]
    }

    var body: some View {
        GeometryReader { geo in
            let scale: CGFloat = layout == .welcome ? 0.64 : compact ? 0.54 : 1
            let w = geo.size.width / scale
            let owlX = w - (layout == .welcome ? 103 : compact ? 338 : 138)
            let cloudColor = cloud
            let h = geo.size.height / scale - (layout == .welcome ? 16 : 44)
            let welcome = layout == .welcome
            let settings = layout == .settings
            ZStack {
                LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
                LinearGradient(colors: [(dark ? Color.black : Color.white).opacity(dark ? 0.32 : 0.45), .clear],
                               startPoint: .leading, endPoint: .trailing)
                Canvas { c, size in
                    c.scaleBy(x: scale, y: scale)
                    func cloudBank(_ x: CGFloat, _ y: CGFloat, _ scale: CGFloat, _ opacity: Double) {
                        var shape = Path()
                        for (dx, dy, r) in [(0, 0, 38), (44, -15, 51), (100, -2, 35), (130, 9, 29)] {
                            let radius = CGFloat(r) * scale
                            shape.addEllipse(in: CGRect(x: x + CGFloat(dx)*scale - radius,
                                                       y: y + CGFloat(dy)*scale - radius,
                                                       width: radius*2, height: radius*2))
                        }
                        c.fill(shape, with: .color(cloudColor.opacity(opacity)))
                    }
                    cloudBank(w - 18, h - 22, 1.24, 0.52)
                    cloudBank(w - 309, h + 1, 0.86, 0.45)
                    cloudBank(w - 82, h + 10, 1.10, 0.85)
                    cloudBank(w - 204, h + 37, 1.15, 0.84)
                    cloudBank(w - 381, h + 31, 1.03, 0.60)
                    cloudBank(-28, h + 56, 1.19, 0.4)
                    if settings { c.translateBy(x: -200, y: -6) }
                    if welcome { c.translateBy(x: 35, y: -12) }
                    var route = Path()
                    route.move(to: CGPoint(x: w-354, y: h-16))
                    route.addCurve(to: CGPoint(x: w-252, y: h-72),
                                   control1: CGPoint(x: w-310, y: h-21), control2: CGPoint(x: w-226, y: h-79))
                    route.addCurve(to: CGPoint(x: w-196, y: h-76),
                                   control1: CGPoint(x: w-285, y: h-65), control2: CGPoint(x: w-248, y: h-20))
                    if !welcome {
                        c.stroke(route, with: .color(.white.opacity(0.82)),
                                 style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 6]))
                    }
                    for (x, y, r) in [(223, 72, 7), (233, 85, 3), (57, 134, 5), (266, 47, 3), (65, 77, 3)] {
                        var star = Path()
                        for n in 0..<8 {
                            let angle = Double(n) * .pi / 4
                            let length = Double(r) * (n.isMultiple(of: 2) ? 1 : 0.32)
                            let pt = CGPoint(x: w - CGFloat(x) + cos(angle) * length,
                                             y: CGFloat(y) + sin(angle) * length)
                            if n == 0 { star.move(to: pt) } else { star.addLine(to: pt) }
                        }
                        star.closeSubpath()
                        c.fill(star, with: .color(.white.opacity(0.96)))
                    }
                }
                LinearGradient(colors: [.clear, Color(nsColor: compact ? .windowBackgroundColor : .controlBackgroundColor)],
                               startPoint: UnitPoint(x: 0.5, y: 0.72), endPoint: .bottom)
                Button {
                    inverted.toggle()
                } label: {
                    Image(nsImage: NSImage(named: "Owl") ?? NSApp.applicationIconImage)
                        .resizable().interpolation(.high).scaledToFit()
                        .frame(width: 132 * scale, height: 132 * scale)
                        .shadow(color: Color.indigo.opacity(0.20), radius: 8, y: 6)
                        .rotationEffect(.degrees(reduceMotion ? 0 : (inverted ? 180 : hovering ? -7 : 0)))
                        .animation(reduceMotion ? nil : .spring(duration: 0.55, bounce: 0.27), value: inverted)
                        .offset(y: !reduceMotion && lifted && checking ? -7 : 0)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Owl")
                .accessibilityHint(compact ? "Turn the owl upside down" : "Show the update summary again")
                .help("Would you like to hear that again?")
                .onHover { value in withAnimation(.spring(duration: 0.35)) { hovering = value } }
                .position(x: owlX * scale, y: welcome ? 57 : (h - (settings ? 114 : 104)) * scale)
            }
        }
        .clipped()
        .task(id: inverted) {
            guard inverted else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { inverted = false }
        }
        .onChange(of: checking, initial: true) { _, flag in
            if flag && !reduceMotion {
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { lifted = true }
            } else {
                withAnimation(.easeOut(duration: 0.2)) { lifted = false }
            }
        }
    }
}

struct Summary: View {
    var model: Library
    let targets: [Finding]
    let inUse: [Finding]
    @State private var inverted = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var body: some View {
        ZStack(alignment: .topLeading) {
            Sky(checking: model.busy, inverted: $inverted).frame(height: 248)
            HStack(spacing: 9) {
                Spacer()
                Text("Hoot-Up").font(.system(size: 14, weight: .bold, design: .rounded))
                Spacer()
            }.padding(.top, 14)
            HStack(spacing: 7) {
                Spacer()
                Button { model.scan() } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 32, height: 32).controlGlass()
                }.help("Check for Updates (⌘R)").accessibilityLabel("Check for Updates").disabled(!model.canCheck)
                Button { model.settings = true } label: {
                    Image(systemName: "gearshape")
                        .frame(width: 32, height: 32).controlGlass()
                }.help("Settings (⌘,)").accessibilityLabel("Settings").disabled(model.updatingHootUp != nil)
            }
            .font(.system(size: 14, weight: .medium)).buttonStyle(.plain)
            .padding(.top, 9).padding(.trailing, 15)
            VStack(alignment: .leading, spacing: 6) {
                Text(inverted && !model.busy ? "Did you get all that?" : model.title)
                    .font(.system(size: 33, weight: .bold, design: .rounded))
                    .tracking(-0.65).lineLimit(1).minimumScaleFactor(0.72)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .smooth(duration: 0.26), value: model.title)
                Text(inverted && !model.busy ? model.title + " · " + String(model.ready.count) + " ready" : model.subtitle)
                    .font(.system(size: 13, weight: .medium)).minimumScaleFactor(0.82)
                    .foregroundStyle(.primary.opacity(0.76)).lineLimit(1)
                Group {
                    if model.confirmingRestart {
                        ProgressView().controlSize(.small).frame(height: 32)
                    } else if let step = model.updatingHootUp {
                        HStack(spacing: 12) {
                            ProgressView().controlSize(.small)
                            if step != .ready && step != .relaunching {
                                Button("Cancel") { model.cancelSelfUpdate() }
                            }
                        }
                    } else if model.scanning {
                        ProgressView(value: Double(model.scanned), total: Double(max(1, model.total)))
                            .frame(width: 182, height: 32)
                    } else if model.checking != nil || model.cleaningVersions {
                        ProgressView().controlSize(.small).frame(height: 32)
                    } else if model.updatingApps {
                        HStack(spacing: 12) {
                            if model.batchSize > 1 {
                                ProgressView(value: Double(model.batchDone), total: Double(model.batchSize))
                                    .frame(width: 150)
                                    .accessibilityLabel("Updates completed")
                            } else {
                                ProgressView().controlSize(.small)
                            }
                            Button(model.restoring ? "Cancel" : "Stop") { model.stop() }.disabled(model.finishingSwap)
                                .help(model.restoring ? "Cancel this restore" : "Stop updates and turn off automatic installs")
                        }
                    } else if !targets.isEmpty || !inUse.isEmpty {
                        Button {
                            model.request(targets, alwaysReview: true, optionalOpen: inUse)
                        } label: {
                            Label(targets.count + inUse.count == 1 ? "Review 1 Update…" : "Review \(targets.count + inUse.count) Updates…",
                                  systemImage: "arrow.down.circle.fill")
                                .font(.system(size: 14, weight: .semibold)).padding(.horizontal, 4)
                        }
                        .prominentGlass()
                        .help("Choose updates and decide which open apps to reopen")
                    } else {
                        Button("Check Again") { model.scan() }.prominentGlass().disabled(!model.canCheck)
                    }
                }.controlSize(.large).buttonBorderShape(.capsule).padding(.top, 10)
            }
            .padding(.leading, 29).padding(.top, 54).padding(.trailing, 235)
        }.frame(height: 182, alignment: .top)
    }
}
