import SwiftUI

@MainActor struct ToolOptionsView: View {
    let tool: EditorTool
    @Binding var settings: ToolSettings
    var initiallyScrolled = false
    var openMath: (() -> Void)? = nil
    /// Tape options only: removes every tape strip from the page.
    var removeAllTapes: (() -> Void)? = nil
    /// Test hook: the detail page to navigate to once the options are on screen.
    var initialPage: DetailPage? = nil
    @StateObject private var quickStyles = PenQuickStyleStore()
    /// The detail page shown in place of the options; a new popover starts at the options.
    @State private var page: DetailPage?
    enum DetailPage: Hashable { case penSettings, writingAids, math }
    @State private var managingStyles = false

    static func panelSize(for tool: EditorTool) -> CGSize {
        switch tool {
        case .pen: return CGSize(width: 393, height: 670)
        case .eraser: return CGSize(width: 393, height: 219)
        case .marker, .pencil: return CGSize(width: 393, height: 384)
        case .shapes: return CGSize(width: 393, height: 426)
        case .lasso: return CGSize(width: 393, height: 663)
        case .laser: return LaserOptionsPanel.size
        default: return CGSize(width: 320, height: 200)
        }
    }
    private let popoverSurface = EditorColors.popover
    private let cardSurface = EditorColors.card
    private let dividerColor = Theme.divider
    private let activeBlue = Theme.activeBlue

    var body: some View {
        options
            .foregroundStyle(.white).background(popoverSurface).tint(activeBlue).buttonStyle(.solidPlain)
            .paintsPopover(popoverSurface)
            .sheet(isPresented: $managingStyles) { QuickStyleManager(store: quickStyles, settings: $settings).environment(\.closePopover, nil) }
            .onAppear { if let initialPage { page = initialPage } }
            .onChange(of: tool) { _, _ in page = nil }
    }
    @ViewBuilder private var options: some View {
        if tool == .laser {
            LaserOptionsPanel(settings: $settings)
        } else {
            PopoverPages(page: $page, root: scrollingOptions) { page in
                switch page {
                case .penSettings: penDetail
                case .math: MathSuggestionSettings(openMath: openMath).frame(width: bodySize.width)
                case .writingAids: WritingAidsView(settings: $settings, width: bodySize.width, titleHeight: 64, surface: popoverSurface)
                }
            }
        }
    }
    /// The tallest popovers in the reference photos.
    private var heightLimit: CGFloat { tool == .lasso ? 662 : 610 }
    private var scrollingOptions: some View {
        ZStack(alignment: .top) {
            ScrollView { panelContent.padding(.top, 64) }
                .defaultScrollAnchor(initiallyScrolled ? .bottom : .top)
            Text(title).font(.reference(17, .semibold))
                .contentTransition(.opacity).editorAnimation(EditorMotion.options, value: title)
                .frame(maxWidth: .infinity).frame(height: 64)
                .background(LinearGradient(stops: [.init(color: popoverSurface, location: 0), .init(color: popoverSurface, location: 0.72), .init(color: popoverSurface.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom))
        }
        .frame(width: bodySize.width)
        .frame(idealHeight: min(bodySize.height, heightLimit), maxHeight: min(bodySize.height, heightLimit))
    }
    private var isTape: Bool { tool == .marker && settings.tape }
    private var bodySize: CGSize { isTape ? CGSize(width: 393, height: 430) : Self.panelSize(for: tool) }
    @ViewBuilder private var panelContent: some View {
        switch tool {
        case .pen: penPanel
        case .eraser: eraserPanel
        case .marker:
            if isTape { TapeOptionsPanel(settings: $settings, removeAll: removeAllTapes) } else { markerPanel }
        case .pencil: pencilPanel
        case .shapes: shapePanel
        case .lasso: lassoPanel
        default: EmptyView()
        }
    }
    private var penPanel: some View {
        VStack(spacing: 0) {
            // The old and the new stroke cross-fade on each other; the drawing itself cannot interpolate.
            ZStack {
                PenTipPreview(settings: settings)
                    .id(settings.penStyle.rawValue + settings.strokePattern.rawValue)
                    .transition(.opacity)
            }
                .editorAnimation(EditorMotion.options, value: settings.penStyle)
                .editorAnimation(EditorMotion.options, value: settings.strokePattern)
                .editorAnimation(EditorMotion.options, value: settings.color)
                .frame(width: 200, height: 63)
                .frame(maxWidth: .infinity)
                .padding(.top, 30)
                .padding(.bottom, 34)
            HStack(spacing: 8) {
                ForEach(PenStyle.allCases, id: \.self) { style in
                    let base = "toolbar/tool_" + (style == .fountain ? "fountainpen" : (style == .brush ? "brushpen" : "ballpen"))
                    option(style.rawValue, asset: base, selectedAsset: base + "_selected_alternate", catalog: OriginalAssets.icons, size: 36, original: true, height: 96, selected: settings.penStyle == style) { settings.penStyle = style }
                }
            }.padding(.horizontal, 20)
            VStack(spacing: 0) {
                if settings.penStyle != .ballpoint {
                    penSlider("Schärfe der Spitze", value: $settings.sharpness)
                    rowDivider
                    penSlider("Druckempfindlichkeit", value: $settings.pressure)
                    rowDivider
                    if settings.penStyle == .fountain {
                        penSlider("Rundung der Spitze", value: $settings.tipRoundness)
                        rowDivider
                    }
                }
                penSlider("Strich-Stabilisierung", value: $settings.stabilization)
            }
            .clipShape(RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous))
            .background(cardSurface, in: RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous))
            .padding(.horizontal, 16).padding(.top, 14)
            sectionTitle("Einstellungen").padding(.top, 18).padding(.bottom, 8)
            VStack(spacing: 0) {
                Button { page = .penSettings } label: { settingsRow("Stift-Einstellungen", chevron: true) }
                rowDivider
                Button { page = .writingAids } label: { settingsRow("Schreibhilfen", chevron: true) }
                rowDivider
                Button { page = .math } label: { settingsRow("Mathe-Assistenz", chevron: true) }
            }.background(cardSurface, in: RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous)).padding(.horizontal, 16)
            sectionTitle("Schnellzugriffsstile").padding(.top, 14).padding(.bottom, 10)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(quickStyles.styles) { style in
                        Button { style.apply(to: &settings) } label: {
                            VStack(spacing: 1) { PenTipPreview(settings: style.preview).frame(width: 24, height: 22); Text(String(format: "%.1f", style.width / 2.83464567)).font(.system(size: 7)).foregroundStyle(Theme.secondary) }.frame(width: 30, height: 36)
                        }
                    }
                    Button { quickStyles.add(settings) } label: { Image(systemName: "plus.circle.dashed").font(.system(size: 30, weight: .light)).foregroundStyle(.white.opacity(0.8)).frame(width: 36, height: 36) }.accessibilityLabel("Aktuellen Stil speichern")
                }.padding(.horizontal, 27)
                    .editorAnimation(EditorMotion.options, value: quickStyles.styles.count)
            }.frame(height: 42)
            Button { managingStyles = true } label: {
                HStack { Text("Palette für Kurzbefehle verwalten"); Spacer(); Text("\(quickStyles.styles.count) \(quickStyles.styles.count == 1 ? "Stil" : "Stile")").foregroundStyle(Theme.secondary); Image(systemName: "chevron.right").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary) }.font(.reference(15)).padding(.horizontal, 16).frame(height: 52)
            }.background(cardSurface, in: RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous)).padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 20)
        }
        .editorAnimation(EditorMotion.options, value: settings.penStyle)
    }
    private var eraserPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(EraserStyle.allCases, id: \.self) { style in
                    let asset = "toolbar/tool_" + (style == .precision ? "eraser" : (style == .standard ? "segment_eraser" : "object_eraser"))
                    // Only the unselected precision art has a 24 pt canvas; its selected art is 36 pt like the others.
                    let smallArt: Bool = style == .precision && settings.eraserStyle != style
                    option(style.rawValue, asset: asset, selectedAsset: asset + "_selected_alternate", catalog: OriginalAssets.icons, size: smallArt ? 24 : 36, original: true, height: 90, selected: settings.eraserStyle == style) { settings.eraserStyle = style }
                }
            }.padding(.horizontal, 20).padding(.top, 17)
            Text(settings.eraserStyle == .stroke ? "Ganze Striche durch einmaliges Berühren löschen" : "Lösche nur die berührten Bereiche").contentTransition(.opacity).editorAnimation(EditorMotion.options, value: settings.eraserStyle).font(.reference(12)).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 31).padding(.top, 12)
        }
    }
    private var markerPanel: some View {
        VStack(spacing: 0) {
            stabilization.padding(.horizontal, 16).padding(.top, 17)
            sectionTitle("Einstellungen").padding(.top, 24).padding(.bottom, 8)
            VStack(spacing: 0) {
                toggle("Verzögerung reduzieren", value: $settings.reduceLatency)
                rowDivider
                toggle("Gerade Linie zeichnen", value: $settings.straightHighlighter)
                rowDivider
                pencilConnection
            }.background(cardSurface, in: RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous)).padding(.horizontal, 16)
        }
    }
    private var shapePanel: some View {
        VStack(spacing: 0) {
            sectionTitle("Einstellungen").padding(.top, 21).padding(.bottom, 10)
            toggle("Halten und Ausrichten erfordern", value: $settings.holdForShapes).background(cardSurface, in: RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous)).padding(.horizontal, 16)
            sectionTitle("Erweiterte Optionen").padding(.top, 22).padding(.bottom, 10)
            VStack(spacing: 0) { toggle("An anderen Formen ausrichten", value: $settings.roundedShapes); rowDivider; toggle("Farbig ausfüllen", value: $settings.fillShapes) }.background(cardSurface, in: RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous)).padding(.horizontal, 16)
            pencilConnection.background(cardSurface, in: RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous)).padding(.horizontal, 16).padding(.top, 20)
        }
    }
    private var pencilPanel: some View {
        VStack(spacing: 16) {
            penDetailContent.padding(.horizontal, 16)
            pencilConnection.background(cardSurface, in: RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous)).padding(.horizontal, 16)
        }.padding(.top, 12).padding(.bottom, 18)
    }
    private var lassoPanel: some View {
        VStack(spacing: 0) {
            sectionTitle("Lasso-Art").padding(.top, 10).padding(.bottom, 10)
            HStack(spacing: 8) {
                option("Rechteckig", asset: "newToolbar/lasso/lasso_mode_rectangular", selectedAsset: "newToolbar/lasso/lasso_mode_rectangular_selected", size: 24, height: 90, selected: settings.rectangularLasso) { settings.rectangularLasso = true }
                option("Freihand", asset: "newToolbar/lasso/lasso_mode_freehand", selectedAsset: "newToolbar/lasso/lasso_mode_freehand_selected", size: 24, height: 90, selected: !settings.rectangularLasso) { settings.rectangularLasso = false }
            }.padding(.horizontal, 20)
            sectionTitle("In Auswahl inbegriffen").padding(.top, 17.5).padding(.bottom, 10)
            VStack(spacing: 0) {
                toggle("Handschrift", value: $settings.selectHandwriting); rowDivider
                toggle("Bilder", value: $settings.selectImages); rowDivider
                toggle("Formen", value: $settings.selectShapes); rowDivider
                toggle("Pfeile", value: $settings.selectArrows); rowDivider
                toggle("Textfelder", value: $settings.selectText); rowDivider
                toggle("Gleichungen", value: $settings.selectEquations); rowDivider
                toggle(EditorChromeLabels.tape, value: $settings.selectTape); rowDivider
                toggle("Notizzettel", value: $settings.selectNotes)
            }.background(cardSurface, in: RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous)).padding(.horizontal, 16).padding(.bottom, 11)
        }
    }
    static func panelTitle(for tool: EditorTool, settings: ToolSettings) -> String {
        if tool == .marker && settings.tape { return EditorChromeLabels.tape }
        switch tool {
        case .pen: return settings.penStyle.rawValue
        case .eraser: return "Radierertyp"
        // The original shows this title untranslated.
        case .shapes: return "Draw Shape"
        case .lasso: return "Lasso-Werkzeug"
        default: return tool.label
        }
    }
    private var title: String { Self.panelTitle(for: tool, settings: settings) }
    private func option(_ title: String, asset: String, selectedAsset: String? = nil, catalog: Bundle? = OriginalAssets.toolbar, size: CGFloat = 24, original: Bool = false, height: CGFloat, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                ZStack {
                    if selected && asset.contains("lasso_mode"), let selectedAsset {
                        OriginalIcon(name: selectedAsset, catalog: catalog, size: size).foregroundStyle(Color(hex: "#00575C"))
                        OriginalIcon(name: asset, catalog: catalog, size: size).foregroundStyle(.white)
                    } else {
                        OriginalIcon(name: selected ? (selectedAsset ?? asset) : asset, catalog: catalog, size: size, original: original || (selected && selectedAsset != nil)).foregroundStyle(.white)
                    }
                }.frame(height: 36).offset(y: asset.contains("lasso_mode") ? 4.5 : (asset.contains("eraser") ? 5 : 0))
                Text(title).font(.reference(11)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(selected ? cardSurface : .clear, in: RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous))
            .editorAnimation(EditorMotion.options, value: selected)
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var stabilization: some View {
        penSlider("Strich-Stabilisierung", value: $settings.highlighterStabilization)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous))
    }
    private func penSlider(_ title: String, value: Binding<Double>) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(title.uppercased()).foregroundStyle(Theme.secondary)
                Spacer()
                Text("\(Int((value.wrappedValue * 100).rounded()))%").monospacedDigit().foregroundStyle(.white)
            }.font(.system(size: 11)).frame(height: 14)
            ReferenceSlider(value: value, knobSize: CGSize(width: 36, height: 24), trackThickness: 2, minimumColor: UIColor(hex: "#3DA6FF"), maximumColor: UIColor(Theme.divider)).frame(height: 30)
                .accessibilityLabel(title)
        }.padding(.horizontal, 16).frame(height: 62)
    }
    private var pencilConnection: some View {
        Button { settings.pencilConnected.toggle(); settings.finger = !settings.pencilConnected } label: { settingsRow(settings.pencilConnected ? "Apple Pencil trennen" : "Apple Pencil verbinden").contentTransition(.opacity).editorAnimation(EditorMotion.options, value: settings.pencilConnected) }
    }
    private var penDetailContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if tool == .pencil {
                VStack(spacing: 0) {
                    sliderRow("Druckempfindlichkeit", value: $settings.pressure)
                }.background(cardSurface, in: RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous))
            }
            VStack(spacing: 0) {
                if tool != .pencil && settings.penStyle != .ballpoint {
                    toggle("Auf Stiftdrehung reagieren", value: $settings.barrelRoll)
                    rowDivider
                    toggle("Stärke nach Geschwindigkeit einstellen", value: $settings.reactToSpeed)
                    rowDivider
                }
                if tool == .pen {
                    toggle("Verzögerung reduzieren", value: $settings.reduceLatency)
                    rowDivider
                }
                toggle("Zeichnen und halten", value: $settings.drawAndHold)
                if settings.drawAndHold {
                    rowDivider
                    toggle("An anderen Formen ausrichten", value: $settings.roundedShapes)
                        .transition(.opacity)
                }
                rowDivider
                if tool == .pen {
                    pencilConnection
                    rowDivider
                }
                toggle("Finger und passive Stifte", value: $settings.finger)
                rowDivider
                HStack {
                    Text("Drucksensor").font(.system(size: 15))
                    Spacer()
                    Picker("Drucksensor", selection: $settings.pressureMode) {
                        ForEach(StylusPressureMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                    }
                    .labelsHidden()
                    .tint(activeBlue)
                }.padding(.horizontal, 16).frame(height: 52)
                rowDivider
                toggle("Einfache Apple-Stifte (Notfall)", value: $settings.appleInk)
            }.background(cardSurface, in: RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous))
            Text("Nur einschalten, falls der Stift nicht schreibt. Dann fehlen Stiftarten, Druck und Glättung.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
                .padding(.horizontal, 8)
        }
        // Rows of another pen fade in and out while those below glide to their place.
        .editorAnimation(EditorMotion.options, value: settings.penStyle)
        .editorAnimation(EditorMotion.options, value: settings.drawAndHold)
    }
    private var penDetail: some View {
        VStack(spacing: 0) {
            Text("Stift-Einstellungen").font(.reference(17, .semibold)).frame(maxWidth: .infinity).frame(height: 64)
            ScrollView {
                penDetailContent.padding(.horizontal, 16).padding(.bottom, 18)
            }
        }
        .frame(width: bodySize.width)
        .frame(maxHeight: 520)
        .foregroundStyle(.white)
        .background(popoverSurface)
        .tint(activeBlue)
    }
    private func sliderRow(_ title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 14))
                Spacer()
                Text("\(Int(value.wrappedValue * 100))%").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            Slider(value: value).tint(activeBlue)
        }.padding(.horizontal, 16).padding(.vertical, 10)
    }
    private func sectionTitle(_ title: String) -> some View { Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, alignment: .leading).frame(height: 18).padding(.horizontal, 31) }
    private func settingsRow(_ title: String, chevron: Bool = false) -> some View { HStack { Text(title); Spacer(); if chevron { Image(systemName: "chevron.right").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary) } }.font(.reference(15)).padding(.horizontal, 16).frame(height: 52).contentShape(Rectangle()) }
    private var rowDivider: some View { Color.clear.frame(height: 0.5).overlay { Rectangle().fill(dividerColor).frame(height: 1).padding(.horizontal, 16) } }
    private func toggle(_ title: String, value: Binding<Bool>) -> some View { Toggle(title, isOn: value).toggleStyle(.reference).font(.reference(15)).padding(.leading, 16).padding(.trailing, 14).frame(height: 52) }
}

/// "Laserpointer": two cards, dot or line. The pointer itself is always red.
struct LaserOptionsPanel: View {
    static let size = CGSize(width: 320, height: 177)
    @Binding var settings: ToolSettings

    var body: some View {
        ZStack(alignment: .topLeading) {
            Text("Laserpointer")
                .font(.reference(17, .semibold))
                .position(x: 160, y: 32)
            card("Punkt", asset: "newToolbar/laser_pointer_dot", trail: false)
                .position(x: 86, y: 116.5)
            card("Linie", asset: "newToolbar/laser_pointer_trail", trail: true)
                .position(x: 234, y: 116.5)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private func card(_ title: String, asset: String, trail: Bool) -> some View {
        let selected: Bool = settings.laserTrail == trail
        return Button { settings.laserTrail = trail } label: {
            ZStack(alignment: .topLeading) {
                art(asset, trail: trail).position(x: 70, y: 31.5)
                Text(title)
                    .font(.reference(11))
                    .position(x: 70, y: 66.5)
            }
            .frame(width: 140, height: 89)
            .background(selected ? EditorColors.capsule : Color.clear, in: RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous))
            .editorAnimation(EditorMotion.options, value: selected)
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func art(_ asset: String, trail: Bool) -> some View {
        if OriginalAssets.image(asset, in: OriginalAssets.toolbar) != nil {
            OriginalIcon(name: asset, size: 33, original: true)
        } else if trail {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1))
                path.addQuadCurve(to: CGPoint(x: 17, y: 1), control: CGPoint(x: 7, y: 11))
            }
            .stroke(Color(hex: ToolSettings.laserInk), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .frame(width: 17, height: 8)
        } else {
            Circle().fill(Color(hex: ToolSettings.laserInk))
                .frame(width: 7, height: 7)
                .shadow(color: Color(hex: ToolSettings.laserInk), radius: 3)
        }
    }
}
