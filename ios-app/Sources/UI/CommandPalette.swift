import SwiftUI

struct EditorBindings: Codable {
    static let key = "nullmini.editor.keys.v1"
    var order = ToolStripItem.allCases.map(\.rawValue)
    var keys = ["pen": "p", "eraser": "e", "lasso": "l", "marker": "m", "text": "t", "hand": "h"]
    var floating = false
    var slots: [ToolStripItem] {
        var seen = Set<ToolStripItem>()
        return (order.compactMap(ToolStripItem.init(rawValue:)) + ToolStripItem.allCases).filter { seen.insert($0).inserted }
    }
    static func read(_ data: Data) -> Self { (try? JSONDecoder().decode(Self.self, from: data)) ?? Self() }
    mutating func assign(_ value: String, to tool: EditorTool) -> Bool {
        let key = value.lowercased()
        if key.isEmpty { keys[tool.rawValue] = nil; return true }
        guard key.count == 1, "abcdefghijklmnopqrstuvwxyz0123456789".contains(key),
              !keys.contains(where: { $0.key != tool.rawValue && $0.value == key }) else { return false }
        keys[tool.rawValue] = key
        return true
    }
}

struct EditorKeySettings: View {
    let settings: ToolSettings
    @AppStorage(EditorBindings.key) private var data = Data()
    @AppStorage("nullmini.editor.toolbarPosition") private var position = EditorToolbarPosition.top.rawValue
    @State private var warning = false
    var config: EditorBindings { EditorBindings.read(data) }
    var body: some View {
        List {
            Section("Werkzeugleiste") {
                Picker("Position", selection: $position) {
                    ForEach(EditorToolbarPosition.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                Toggle("Schwebende Kurzleiste", isOn: Binding(get: { config.floating }, set: { value in edit { $0.floating = value } }))
                ForEach(config.slots) { item in
                    HStack {
                        Text(item.label(settings))
                        Spacer()
                        Button { move(item, -1) } label: { Image(systemName: "arrow.up") }.disabled(item == config.slots.first)
                        Button { move(item, 1) } label: { Image(systemName: "arrow.down") }.disabled(item == config.slots.last)
                    }.buttonStyle(.borderless)
                }
            }
            Section("⌘⌥ + Buchstabe oder Ziffer · Suche mit ⌘K") {
                ForEach(EditorTool.allCases, id: \.self) { tool in
                    HStack {
                        Text(tool.label)
                        Spacer()
                        TextField("–", text: Binding(get: { config.keys[tool.rawValue] ?? "" }, set: { key in
                            edit { warning = !$0.assign(key, to: tool) }
                        })).autocorrectionDisabled().textInputAutocapitalization(.never).frame(width: 50)
                    }
                }
            }
            Button("Standard wiederherstellen") { data = Data(); position = EditorToolbarPosition.top.rawValue }
        }
        .navigationTitle("Reihenfolge & Tastatur")
        .alert("Taste belegt oder ungültig", isPresented: $warning) { Button("OK") {} } message: {
            Text("Entferne zuerst die bisherige Belegung. Erlaubt sind a–z und 0–9.")
        }
    }
    func edit(_ change: (inout EditorBindings) -> Void) {
        var c = config
        change(&c)
        if let encoded = try? JSONEncoder().encode(c) { data = encoded }
    }
    func move(_ item: ToolStripItem, _ step: Int) {
        guard let i = config.slots.firstIndex(of: item), config.slots.indices.contains(i + step) else { return }
        edit { c in c.order = c.slots.map(\.rawValue); c.order.swapAt(i, i + step) }
    }
}

struct ToolPalette: View {
    @Binding var settings: ToolSettings
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    var body: some View {
        NavigationStack {
            List(EditorTool.allCases.filter { query.isEmpty || $0.label.localizedCaseInsensitiveContains(query) }, id: \.self) { tool in
                Button(tool.label, systemImage: tool.symbol) { settings.tool = tool; dismiss() }
            }.searchable(text: $query).navigationTitle("Werkzeug suchen")
        }
    }
}

struct ToolShortcuts: View {
    @Binding var settings: ToolSettings
    @Binding var search: Bool
    @AppStorage(EditorBindings.key) private var data = Data()
    @AppStorage("nullmini.editor.floatX") private var x = 0.5
    @AppStorage("nullmini.editor.floatY") private var y = 0.15
    @GestureState private var delta = CGSize.zero
    var config: EditorBindings { EditorBindings.read(data) }
    var body: some View {
        GeometryReader { geo in
            let slots = config.slots.filter { ToolStripItem.visible(settings).contains($0) }
            let width = min(CGFloat(slots.count + 2) * 44, geo.size.width)
            let px = CGFloat(x) * geo.size.width
            let py = CGFloat(y) * geo.size.height
            if config.floating {
                HStack(spacing: 0) {
                    Image(systemName: "line.3.horizontal").frame(width: 44, height: 44).contentShape(Rectangle())
                        .gesture(DragGesture(coordinateSpace: .global).updating($delta) { v, d, _ in d = v.translation }
                            .onEnded { v in
                                x = min(1, max(0, Double((px + v.translation.width) / max(1, geo.size.width))))
                                y = min(1, max(0, Double((py + v.translation.height) / max(1, geo.size.height))))
                            })
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(slots) { slot in
                                Button { slot.select(in: &settings) } label: {
                                    Image(systemName: slot.tool(settings).symbol).frame(width: 44, height: 44)
                                }.accessibilityLabel(slot.label(settings))
                            }
                            Button { search = true } label: { Image(systemName: "magnifyingglass").frame(width: 44, height: 44) }
                        }
                    }
                }.frame(width: width, height: 44).background(.regularMaterial, in: Capsule()).shadow(radius: 3)
                    .position(x: min(geo.size.width - width/2, max(width/2, px + delta.width)),
                              y: min(geo.size.height - 22, max(22, py + delta.height)))
            }
            Group {
                Button("Werkzeug suchen") { search = true }.keyboardShortcut("k", modifiers: .command)
                ForEach(EditorTool.allCases, id: \.self) { tool in
                    if let key = config.keys[tool.rawValue]?.first {
                        Button(tool.label) { settings.tool = tool }.keyboardShortcut(KeyEquivalent(key), modifiers: [.command, .option])
                    }
                }
            }.frame(width: 0, height: 0).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
