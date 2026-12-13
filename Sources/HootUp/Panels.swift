import SwiftUI
import HootUpKit

struct Review: View {
    var model: Library
    @State private var excluded: Set<String>
    init(model: Library) {
        self.model = model
        _excluded = State(initialValue: model.reviewUnchecked)
    }

    private var selected: [Finding] {
        model.review.filter { !excluded.contains($0.id) && !model.mustQuitManually($0) }
    }
    private var willReopen: Bool { selected.contains { model.reviewReopen[$0.id] != nil } }
    private var action: String {
        if willReopen { return "Quit, Update & Reopen" }
        return selected.count == 1 ? "Update 1 App" : "Update \(selected.count) Apps"
    }
    private var duplicateNames: Set<String> {
        Set(Dictionary(grouping: model.items, by: { $0.app.name }).filter { $0.value.count > 1 }.keys)
    }

    private func versions(_ item: Finding) -> String {
        guard let release = item.release else { return item.app.version }
        if release.version == item.app.version, let build = release.build {
            return "\(release.version) · Build \(item.app.build) → \(build)"
        }
        return "\(item.app.version) → \(release.version)"
    }

    var body: some View {
        let duplicates = duplicateNames
        VStack(alignment: .leading, spacing: 14) {
            Text("Review updates").font(.title.bold())
            Text(model.retention.explanation)
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            if !model.reviewReopen.isEmpty {
                Label(willReopen
                      ? "Save your work first. Once each update is verified, Hoot-Up asks the app to quit and reopens it after installation. It never forces a quit. Windows may not return."
                      : "Open apps start unchecked. Select one to quit, update and reopen it.",
                      systemImage: willReopen ? "exclamationmark.triangle" : "info.circle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(model.review) { item in
                        Toggle(isOn: Binding(get: { !excluded.contains(item.id) }, set: { enabled in
                            if enabled { excluded.remove(item.id) } else { excluded.insert(item.id) }
                        })) {
                            HStack {
                                Icon(path: item.id)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.app.name).font(.headline)
                                    Text(versions(item)).foregroundStyle(.secondary)
                                    if model.reviewReopen[item.id] != nil {
                                        Label("Quit, update & reopen", systemImage: "arrow.triangle.2.circlepath")
                                            .font(.caption.bold()).foregroundStyle(.tint)
                                    } else if model.mustQuitManually(item) {
                                        Text("Quit this app yourself, then review again.").font(.caption).foregroundStyle(.primary)
                                    }
                                    if duplicates.contains(item.app.name) {
                                        Text((item.id as NSString).abbreviatingWithTildeInPath)
                                            .font(.caption).foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Spacer()
                                if !item.permitsAuto { Text("Manual").font(.callout).foregroundStyle(.secondary) }
                                if let size = item.release?.size {
                                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)).font(.callout)
                                }
                            }.contentShape(Rectangle())
                        }.toggleStyle(.checkbox).disabled(model.mustQuitManually(item)).padding(.vertical, 4)
                    }
                }.padding(.horizontal, 4)
            }.frame(height: min(model.reviewReopen.isEmpty ? 238 : 180,
                                CGFloat(model.review.count) * (duplicates.isEmpty && model.reviewReopen.isEmpty && model.reviewUnchecked.isEmpty ? 58 : 84)))
            if model.automatic || model.review.contains(where: { model.pending.contains($0.id) }) {
                Text("Unchecking an app affects this batch only. To prevent a scheduled update, choose Skip This Version in the app’s ••• menu.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Button("App Management…") { AccessGuide.show() }.buttonStyle(.link)
                    .disabled(!AppLocation.canConfigure)
                Spacer()
                Button("Cancel") { model.review = [] }.keyboardShortcut(.cancelAction)
                Button(action) {
                    let targets = selected
                    let reopen = model.reviewReopen
                    model.review = []
                    model.begin(targets, reopen: reopen)
                }.disabled(selected.isEmpty || model.busy).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 510)
    }
}

struct Coverage: View {
    var model: Library
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Update coverage").font(.title3.bold())
            Text("\(model.checked) of \(model.items.count) apps checked").foregroundStyle(.secondary)
            ForEach(Source.allCases, id: \.self) { source in
                let group = model.items.filter { $0.app.source == source }
                if !group.isEmpty {
                    HStack {
                        Text(source.rawValue)
                        Spacer()
                        Text("\(group.filter(\.checked).count) / \(group.count)").monospacedDigit()
                    }
                }
            }
            Divider()
            Text("Apps with no compatible source stay unchecked. Setapp manages its own updates.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("See All Apps") { model.page = .library; dismiss() }
        }.padding(18).frame(width: 260)
    }
}
