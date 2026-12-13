import SwiftUI
import HootUpKit

/// One glass surface per control. The sliding selection is an inset tint,
/// so the glass samples the sky once across the whole navigation control.
struct AppNavigation: View {
    @Bindable var model: Library
    @Binding var filter: Source?
    @FocusState private var searching: Bool
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered: Page?

    var body: some View {
        Group {
            if #available(macOS 26, *) {
                GlassEffectContainer(spacing: 6) { controls }
            } else {
                controls
            }
        }
        .padding(.horizontal, 25).padding(.bottom, 10)
    }

    private var controls: some View {
        HStack(spacing: 11) {
            if #available(macOS 26, *) {
                HStack(spacing: 1) {
                    ForEach(Page.allCases, id: \.self) { page in
                        let selected = page == model.page
                        Button { model.page = page } label: {
                            Text(page.rawValue)
                                .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                .lineLimit(1).frame(width: 83, height: 30)
                                .foregroundStyle(selected ? .white : Color.primary)
                                .background {
                                    if selected {
                                        Capsule()
                                            .fill(Color.hootIndigo.gradient)
                                            .overlay(Capsule().strokeBorder(.white.opacity(contrast == .increased ? 0.9 : 0.26)))
                                            .matchedGeometryEffect(id: "selection", in: selection)
                                    } else if hovered == page {
                                        Capsule().fill(.primary.opacity(0.08))
                                    }
                                }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .onHover { inside in hovered = inside ? page : nil }
                    }
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: model.page)
                .padding(4)
                .glassEffect(.regular.interactive(), in: Capsule())
                .accessibilityElement(children: .contain)
                .accessibilityLabel("View")
            } else {
                Picker("Show", selection: $model.page) {
                    ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            Spacer(minLength: 0)
            if model.page == .library {
                Menu {
                    Picker("Source", selection: $filter) {
                        Text("All Sources").tag(nil as Source?)
                        ForEach(Source.allCases, id: \.self) { Text($0.rawValue).tag($0 as Source?) }
                    }
                } label: {
                    Image(systemName: filter == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        .font(.system(size: 16)).frame(width: 34, height: 34)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .frame(width: 38, height: 38).contentShape(Circle())
                    .controlGlass().help(filter?.rawValue ?? "Filter by source")
                    .accessibilityLabel("Filter by source")
                    .accessibilityValue(filter?.rawValue ?? "All Sources")
            }
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $model.query).textFieldStyle(.plain)
                    .focused($searching).onExitCommand { model.query = ""; searching = false }
                if !model.query.isEmpty {
                    Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 13).frame(width: 168, height: 38)
            .controlGlass()
            .overlay(Capsule().strokeBorder(searching ? Color.accentColor : .clear, lineWidth: 2))
            .background(Button("Find") { searching = true }.keyboardShortcut("f").hidden())
        }
    }
}

extension Color {
    static let hootIndigo = Color(red: 0.335, green: 0.255, blue: 0.829)
}

extension View {
    @ViewBuilder func controlGlass() -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular.interactive(), in: Capsule())
        } else {
            background(.regularMaterial, in: Capsule())
        }
    }
    @ViewBuilder func prominentGlass() -> some View {
        if #available(macOS 26, *) {
            buttonStyle(.glassProminent).tint(.hootIndigo)
        } else {
            buttonStyle(.borderedProminent).tint(.hootIndigo)
        }
    }
}
