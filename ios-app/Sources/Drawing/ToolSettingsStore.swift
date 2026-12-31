import Foundation

enum ToolSettingsStore {
    private static let key = "nullmini.toolSettings.v1"
    /// What a key missing from stored settings means: the defaults from before the photo defaults.
    /// Only an install with nothing stored starts with `ToolSettings()`.
    private static var existingInstallDefaults: ToolSettings {
        let blue = "display-p3:#69A7F8", width = PenWidthModel.penPresets[1]
        let pen = ToolStrokeStyle(color: blue, width: width, widthPresets: PenWidthModel.penPresets)
        var styles = ToolSettings.defaultToolStyles
        for tool in [EditorTool.pen, .shapes, .geometry] { styles[tool.rawValue] = pen }
        styles[EditorTool.marker.rawValue] = ToolStrokeStyle(color: "display-p3:#EFCB4A", width: PenWidthModel.markerPresets[1], widthPresets: PenWidthModel.markerPresets)
        var old = ToolSettings()
        old.color = blue; old.width = width
        old.toolStyles = styles
        old.fillShapes = false; old.roundedShapes = false; old.straightHighlighter = false
        old.rectangularLasso = false; old.eraserAutoDeselect = true
        old.eraserFilters = EraserFilters(marker: false)
        return old
    }
    static func load(defaults: UserDefaults = .standard) -> ToolSettings {
        guard let saved = defaults.data(forKey: key),
              let values = try? JSONSerialization.jsonObject(with: saved) as? [String: Any],
              let baseline = try? JSONEncoder().encode(existingInstallDefaults),
              var merged = try? JSONSerialization.jsonObject(with: baseline) as? [String: Any] else { return ToolSettings() }
        // Missing/new fields retain the defaults the install already had. One obsolete enum value must not discard other preferences.
        for (key, value) in values where merged[key] != nil {
            var candidate = merged; candidate[key] = value
            if let data = try? JSONSerialization.data(withJSONObject: candidate), (try? JSONDecoder().decode(ToolSettings.self, from: data)) != nil { merged = candidate }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: merged), var result = try? JSONDecoder().decode(ToolSettings.self, from: data) else { return ToolSettings() }
        func unit(_ value: Double, fallback: Double) -> Double { value.isFinite ? min(1, max(0, value)) : fallback }
        result.width = result.width.isFinite ? min(100, max(0.1, result.width)) : 1
        let defaultPresets: [CGFloat] = [1, 2, 4]
        result.widthPresets = (0..<3).map { i in let v = result.widthPresets.indices.contains(i) ? result.widthPresets[i] : defaultPresets[i]; return v.isFinite ? min(100, max(0.1, v)) : defaultPresets[i] }
        var sanitizedStyles = existingInstallDefaults.toolStyles
        for (styleKey, style) in result.toolStyles where sanitizedStyles[styleKey] != nil {
            let clampedWidth = style.width.isFinite ? min(100, max(0.1, style.width)) : (sanitizedStyles[styleKey]?.width ?? 1)
            let clampedPresets = (0..<3).map { i in
                let v = style.widthPresets.indices.contains(i) ? style.widthPresets[i] : defaultPresets[i]
                return v.isFinite ? min(100, max(0.1, v)) : defaultPresets[i]
            }
            sanitizedStyles[styleKey] = ToolStrokeStyle(color: style.color.isEmpty ? (sanitizedStyles[styleKey]?.color ?? "#000001") : style.color, width: clampedWidth, widthPresets: clampedPresets)
        }
        for (styleKey, style) in sanitizedStyles { if let tool = EditorTool(rawValue: styleKey) { sanitizedStyles[styleKey] = PenWidthModel.migrated(style, tool: tool) } }
        let live = PenWidthModel.migrated(ToolStrokeStyle(color: result.color, width: result.width, widthPresets: result.widthPresets), tool: result.tool)
        result.widthPresets = live.widthPresets; result.width = live.width
        result.toolStyles = sanitizedStyles
        result.syncCurrentToolStyle()
        result.pressure = unit(result.pressure, fallback: 0.5); result.sharpness = unit(result.sharpness, fallback: 0.5)
        result.tipRoundness = unit(result.tipRoundness, fallback: 0.5)
        result.stabilization = unit(result.stabilization, fallback: 0.22); result.highlighterStabilization = unit(result.highlighterStabilization, fallback: 1)
        // Older builds persisted 52 % as their default; Goodnotes writes with about 22 %.
        if abs(result.stabilization - PenWidthModel.legacyStabilization) < 0.0005 { result.stabilization = PenWidthModel.defaultStabilization }
        result.tapeWidth = result.tapeWidth.isFinite ? min(60, max(2, result.tapeWidth)) : PenWidthModel.tapePresets[1]
        result.fillOpacity = unit(result.fillOpacity, fallback: 1); result.eraserSize = min(2, max(0, result.eraserSize))
        // Older settings have no writing tool: a stored writing tool is the last one used.
        if ToolSettings.writingTools.contains(result.tool) { result.writingTool = result.tool }
        else if !ToolSettings.writingTools.contains(result.writingTool) { result.writingTool = .pen }
        result.readOnly = false
        return result
    }
    static func save(_ value: ToolSettings, defaults: UserDefaults = .standard) {
        var preferences = value; preferences.readOnly = false
        if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: key) }
    }
}

/// Only writing preferences are scoped to a notebook. Navigation, toolbar layout,
/// selection filters and the active tool continue to follow the global settings.
extension ToolSettingsStore {
    static let profileModeChanged = Notification.Name("nullmini.writing.modeChanged")
    private static func profileKey(_ id: String) -> String { "nullmini.writing.v1." + id }

    static func usesProfile(_ id: String, defaults: UserDefaults = .standard) -> Bool {
        defaults.data(forKey: profileKey(id)) != nil
    }

    static func load(for id: String, defaults: UserDefaults = .standard) -> ToolSettings {
        var result = load(defaults: defaults)
        if let data = defaults.data(forKey: profileKey(id)),
           let local = try? JSONDecoder().decode(ToolSettings.self, from: data) {
            result.applyWriting(from: local)
        }
        return result
    }

    static func setProfile(_ settings: ToolSettings?, for id: String, defaults: UserDefaults = .standard) {
        let wasEnabled = usesProfile(id, defaults: defaults)
        defer {
            if wasEnabled != usesProfile(id, defaults: defaults) {
                NotificationCenter.default.post(name: profileModeChanged, object: id)
            }
        }
        guard var settings else {
            defaults.removeObject(forKey: profileKey(id))
            return
        }
        settings.readOnly = false
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: profileKey(id)) }
    }

    static func save(_ value: ToolSettings, for id: String, defaults: UserDefaults = .standard) {
        guard usesProfile(id, defaults: defaults) else { return save(value, defaults: defaults) }
        setProfile(value, for: id, defaults: defaults)
        var shared = value
        // This runs during slider movement. Avoid migrating every field on each save.
        let global = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(ToolSettings.self, from: $0) }
            ?? load(defaults: defaults)
        shared.applyWriting(from: global)
        if ToolSettings.styleKey(for: shared.tool) == nil {
            shared.color = global.color
            shared.width = global.width
            shared.widthPresets = global.widthPresets
        }
        save(shared, defaults: defaults)
    }
}

extension ToolSettings {
    mutating func applyWriting(from source: ToolSettings) {
        for target in Self.writingTools {
            toolStyles[target.rawValue] = source.toolStyles[target.rawValue]
        }
        if Self.writingTools.contains(tool), let style = toolStyles[tool.rawValue] {
            color = style.color
            width = style.width
            widthPresets = style.widthPresets
        }
        penStyle = source.penStyle
        pressureMode = source.pressureMode
        pressure = source.pressure
        sharpness = source.sharpness
        tipRoundness = source.tipRoundness
        stabilization = source.stabilization
        highlighterStabilization = source.highlighterStabilization
        reduceLatency = source.reduceLatency
        strokePattern = source.strokePattern
        reactToSpeed = source.reactToSpeed
        barrelRoll = source.barrelRoll
        appleInk = source.appleInk
        pencilConnected = source.pencilConnected
        finger = source.finger
        straightHighlighter = source.straightHighlighter
        holdForShapes = source.holdForShapes
        drawAndHold = source.drawAndHold
    }
}
