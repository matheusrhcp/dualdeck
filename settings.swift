import SwiftUI
import UserNotifications

// Main window: a dashboard of cards around a live drawing of the controller.

final class SettingsModel: ObservableObject {
    let output: DualSenseOutput
    private var loading = false
    @Published var s: DSSettings { didSet { if !loading { output.settings = s } } }
    init(_ o: DualSenseOutput) { output = o; s = o.settings }

    /// Selects a controller and shows its settings.
    func select(_ serial: String) {
        output.selectedSerial = serial
        loading = true; s = output.settings; loading = false
        output.identify(serial)
    }

    /// Battery saver: lights off, triggers off, weak rumble, speaker muted, turn off after 10 idle minutes.
    /// The previous settings are kept and come back when it is turned off.
    @Published var eco = UserDefaults.standard.bool(forKey: "ecoOn")
    func setEco(_ on: Bool) {
        guard on != eco else { return }
        let d = UserDefaults.standard
        if on {
            if let b = try? JSONEncoder().encode(s) { d.set(b, forKey: "ecoBackup") }
            d.set(PowerManager.shared.idleMinutes, forKey: "ecoIdleBackup")
            var e = s
            e.lightEffect = .fixed; e.red = 0; e.green = 0; e.blue = 0
            e.playerLEDs = 0; e.micLED = .off; e.brightness = .low
            e.left.mode = .off; e.right.mode = .off
            e.rumbleStrong = 0; e.rumbleSoft = 0; e.rumbleReduction = 6
            e.speakerVolume = 0
            s = e
            let idle = PowerManager.shared.idleMinutes
            if idle == 0 || idle > 10 { PowerManager.shared.idleMinutes = 10 }
        } else {
            if let b = d.data(forKey: "ecoBackup"), let old = try? JSONDecoder().decode(DSSettings.self, from: b) { s = old }
            else { s.rumbleReduction = nil }
            PowerManager.shared.idleMinutes = d.integer(forKey: "ecoIdleBackup")
            d.removeObject(forKey: "ecoBackup")
        }
        eco = on; d.set(on, forKey: "ecoOn")
    }
}

/// "Controle 1 · 65%" picker, shown when more than one DualSense is connected.
struct PadPicker: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.automatic.rawValue
    @ObservedObject var pads = PadsModel.shared
    let m: SettingsModel
    var body: some View {
        let _ = language
        if pads.list.count > 1 {
            Picker("", selection: Binding(get: { pads.selected ?? pads.list.first?.id ?? "" }, set: { m.select($0) })) {
                ForEach(pads.list) { p in
                    Text(L("Controle") + " \(p.number)" + (p.battery.map { " · \($0)%" } ?? "") + (p.bluetooth ? "" : " · USB")).tag(p.id)
                }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            .help(L("Escolha o controle a configurar; ele vibra para você saber qual é."))
        }
    }
}

/// Connection and battery, fed by App.refresh().
final class StatusModel: ObservableObject {
    static let shared = StatusModel()
    @Published var connected = false
    @Published var name = "DualSense"
    @Published var battery: Int?
    @Published var charging = false
    @Published var full = false
    @Published var headphones = false
    var stateText: String { full ? L("Carga completa") : charging ? L("Carregando") : L("Em uso") }
}

/// Battery drawn to its level: green / yellow / red, a bolt while charging.
struct BatteryGlyph: View {
    let level: Int?
    var charging = false
    var height: CGFloat = 13
    var body: some View {
        let f = Double(level ?? 0) / 100
        let color: Color = level == nil ? .secondary : f <= 0.2 ? .red : f <= 0.4 ? .yellow : .green
        HStack(spacing: 1.5) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height * 0.28).strokeBorder(.primary.opacity(0.55), lineWidth: 1.2)
                GeometryReader { g in
                    RoundedRectangle(cornerRadius: height * 0.18).fill(color)
                        .frame(width: max(0, (g.size.width - 4) * f))
                        .padding(2)
                }
                if charging {
                    Image(systemName: "bolt.fill").font(.system(size: height * 0.7, weight: .bold))
                        .foregroundStyle(.white).shadow(radius: 1)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(width: height * 2, height: height)
            RoundedRectangle(cornerRadius: 1).fill(.primary.opacity(0.55)).frame(width: 2, height: height * 0.4)
        }
    }
}

// MARK: - Building blocks

private let defaultAccent = Color(red: 0, green: 0.4, blue: 1.0)   // DualDeck Electric Blue #0066FF

private struct ThemeKey: EnvironmentKey { static let defaultValue = defaultAccent }
extension EnvironmentValues {
    var theme: Color { get { self[ThemeKey.self] } set { self[ThemeKey.self] = newValue } }
}

/// Controller image (1200x809) and masks of its parts, exported from Piero Unisono's DualSense mockup PSD.
enum PhotoMasks {
    static let photo: NSImage? = Bundle.main.image(forResource: "controller")
    static let lightbar: NSImage? = Bundle.main.image(forResource: "mask_led")
    /// The bumpers' own light and shade (grey, alpha = bumper), to be multiplied by a colour.
    static let leftTrigger: NSImage? = Bundle.main.image(forResource: "shade_l2")
    static let rightTrigger: NSImage? = Bundle.main.image(forResource: "shade_r2")
}

struct Card<Content: View>: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.automatic.rawValue
    @Environment(\.theme) private var accent
    let kicker: String
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        let _ = language
        VStack(alignment: .leading, spacing: 12) {
            Text(kicker).font(.system(size: 14, weight: .semibold))   // one neutral title; the colour is for active controls
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CardBackground())
    }
}

struct ValueSlider: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.automatic.rawValue
    @Environment(\.theme) private var accent
    let icon: String, label: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var body: some View {
        let _ = language
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: icon).foregroundStyle(.secondary).frame(width: 16)
                Text(label).font(.callout)
                Spacer()
                Text("\(Int(((value - range.lowerBound) / (range.upperBound - range.lowerBound) * 100).rounded()))%")
                    .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range).tint(accent)
        }
    }
}

struct Row<C: View>: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.automatic.rawValue
    @Environment(\.theme) private var accent
    let icon: String, label: String
    @ViewBuilder var control: C
    var body: some View {
        let _ = language
        HStack {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 16)
            Text(label).font(.callout).lineLimit(1).fixedSize()
            Spacer(minLength: 6)
            control
        }
    }
}

// MARK: - Controller drawing

/// Image of a DualSense (Resources/controller.png, 1200x809) with the parts the app controls drawn on top.
struct ControllerArt: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.automatic.rawValue
    @Environment(\.theme) private var accent
    let s: DSSettings
    var testing = false
    @State private var phase = 0.0
    private let timer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    private var lightColor: Color {
        switch s.lightEffect {
        case .game: return Color(red: 0.2, green: 0.35, blue: 1)
        case .fixed: return Color(red: s.red, green: s.green, blue: s.blue)
        case .rainbow: return Color(hue: phase, saturation: 1, brightness: 1)
        case .battery: let c = batteryColor(StatusModel.shared.battery); return Color(red: c.0, green: c.1, blue: c.2)
        }
    }
    private var glow: Double { [1.0, 0.65, 0.35][s.brightness.rawValue] }

    var body: some View {
        let _ = language
        GeometryReader { g in
            let k = g.size.width / 1200   // image pixels to points
            ZStack(alignment: .topLeading) {
                if let img = PhotoMasks.photo {
                    Image(nsImage: img).resizable().interpolation(.high)
                        .frame(width: g.size.width, height: 809 * k)
                        .shadow(color: .black.opacity(0.35), radius: 18, y: 12)
                }
                // triggers and lightbar: the photo's own pixels, recoloured
                if s.left.mode != .off { tinted(PhotoMasks.leftTrigger, k: k) }
                if s.right.mode != .off { tinted(PhotoMasks.rightTrigger, k: k) }
                masked(PhotoMasks.lightbar, lightColor, glow: glow, k: k)
                // player LEDs under the touchpad
                HStack(spacing: 9 * k) {
                    ForEach(0..<5) { i in
                        Capsule().fill(playerOn(i) ? Color.white : .clear)
                            .shadow(color: playerOn(i) ? .white : .clear, radius: 4 * k)
                            .frame(width: 14 * k, height: 5 * k)
                    }
                }.position(x: 597 * k, y: 289 * k)
                if testing { TesterOverlay(k: k, accent: accent) }
                // mute LED
                Capsule().fill(micColor).frame(width: 52 * k, height: 11 * k)
                    .shadow(color: micColor == .clear ? .clear : .orange, radius: 6 * k)
                    .position(x: 601 * k, y: 469 * k)
            }
        }
        .aspectRatio(1200 / 809, contentMode: .fit)
        .frame(minWidth: 320, maxWidth: 820)
        .padding(.vertical, 14)
        .onReceive(timer) { _ in phase = (phase + 0.005).truncatingRemainder(dividingBy: 1) }
    }

    /// An altered trigger shows white; light grey when the chosen colour is itself white.
    private var triggerColor: Color {
        let white = s.lightEffect == .fixed && min(s.red, s.green, s.blue) > 0.85
        return white ? Color(white: 0.7) : .white
    }

    /// Recolours a part: its grey shading multiplied by the theme colour, so the relief stays.
    private func tinted(_ shade: NSImage?, k: CGFloat) -> some View {
        Group {
            if let shade {
                Image(nsImage: shade).resizable().interpolation(.high)
                    .frame(width: 1200 * k, height: 809 * k)
                    .colorMultiply(triggerColor)
            }
        }
    }

    private func masked(_ mask: NSImage?, _ color: Color, glow: Double, k: CGFloat) -> some View {
        Group {
            if let mask {
                Rectangle().fill(color)
                    .frame(width: 1200 * k, height: 809 * k)
                    .mask(Image(nsImage: mask).resizable().interpolation(.high))
                    .shadow(color: color.opacity(glow * 0.7), radius: 5 * k)
                    .shadow(color: color.opacity(glow * 0.35), radius: 14 * k)
            }
        }
    }

    private var micColor: Color {
        switch s.micLED {
        case .on: return .orange
        case .pulse: return .orange.opacity(abs(sin(phase * 60)))
        default: return .clear
        }
    }
    private func playerOn(_ i: Int) -> Bool {
        let masks = [0x00, 0x04, 0x0A, 0x15, 0x1B, 0x1F]
        guard s.playerLEDs >= 0 else { return i == 2 }
        return masks[min(5, s.playerLEDs)] & (1 << i) != 0
    }
}

// MARK: - Cards

struct TriggerCard: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.automatic.rawValue
    @Environment(\.theme) private var accent
    let title: String
    @Binding var t: TriggerSetting
    var body: some View {
        let _ = language
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.system(size: 15, weight: .bold))
                Spacer()
                Picker("", selection: $t.mode) {
                    ForEach(TriggerMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().frame(maxWidth: 200)
                .id(language)   // the native pop-up keeps old item titles otherwise
            }
            TriggerDiagram(t: t, accent: accent)
            if t.mode != .off {
                ValueSlider(icon: "arrow.down.to.line", label: L("Início"), value: $t.start, range: 0...0.9)
                ValueSlider(icon: "bolt.fill", label: L("Força"), value: $t.strength, range: 0.05...1)
            } else {
                Text(L("Sem resistência: o gatilho fica como o jogo deixar.")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// The trigger's travel, top to bottom: where the effect starts and how strong it is.
struct TriggerDiagram: View {
    let t: TriggerSetting
    let accent: Color
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, on = t.mode != .off
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.08))
                if on {
                    Capsule().fill(accent.opacity(0.25 + 0.75 * t.strength))
                        .frame(width: max(12, w * (1 - t.start)))
                        .offset(x: w * t.start)
                    Rectangle().fill(.primary).frame(width: 2, height: 22).offset(x: w * t.start - 1)
                }
            }
            .frame(height: 14)
            .frame(maxHeight: .infinity)
        }
        .frame(height: 26)
        .overlay(alignment: .bottomLeading) {
            HStack {
                Text(L("solto")); Spacer(); Text(L("apertado"))
            }.font(.system(size: 9)).foregroundStyle(.secondary).offset(y: 12)
        }
        .padding(.bottom, 10)
    }
}

struct StatusCard: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.automatic.rawValue
    @ObservedObject var st = StatusModel.shared
    var body: some View {
        let _ = language
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(st.connected ? .green : .gray).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(st.connected ? st.name : L("Nenhum DualSense conectado")).font(.system(size: 13, weight: .semibold))
                    if let b = st.battery {
                        Text(L("Bateria") + " \(b)% · " + st.stateText.lowercased()).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let b = st.battery {
                ProgressView(value: Double(b), total: 100).tint(b <= 20 ? .red : .green)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CardBackground())
    }
}

struct FirmwareRow: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.automatic.rawValue
    @Environment(\.theme) private var accent
    @ObservedObject var m: FirmwareModel
    @State private var confirm = false
    var body: some View {
        let _ = language
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "cpu").foregroundStyle(.secondary).frame(width: 16)
                Text("Firmware").font(.callout)
                if let c = m.current { Text(c).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary) }
                Spacer()
                if m.phase == .ready && m.updateAvailable {
                    Button(L("Instalar") + " " + (m.latest ?? "")) { confirm = true }.buttonStyle(.borderedProminent)
                } else if case .busy = m.phase {
                    ProgressView().controlSize(.small)
                } else {
                    Button(L("Verificar")) { Task { await m.check() } }
                        .disabled(m.phase == .updating || FirmwareModel.tool == nil)
                }
            }
            Group {
                switch m.phase {
                case .idle: Text(L("Pelo cabo USB de dados.")).foregroundStyle(.secondary)
                case .busy(let s): Text(s).foregroundStyle(.secondary)
                case .ready: Text(m.updateAvailable ? L("Atualização disponível.") : L("Firmware atualizado."))
                        .foregroundStyle(m.updateAvailable ? .orange : .green)
                case .updating: ProgressView(value: m.progress) { Text(L("Gravando… não desconecte o cabo.")) }
                case .done(let s): Text(s).foregroundStyle(.green)
                case .failed(let s): Text(s).foregroundStyle(.red).lineLimit(3).textSelection(.enabled)
                }
            }.font(.caption).padding(.leading, 24)
        }
        .confirmationDialog(L("Instalar") + " firmware \(m.latest ?? "")?", isPresented: $confirm) {
            Button(L("Instalar")) { Task { await m.install() } }
        } message: {
            Text(L("Mantenha o cabo conectado e o Mac ligado até o fim. Interromper a gravação pode deixar o controle inutilizável."))
        }
    }
}

// MARK: - Window content

struct SettingsView: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.automatic.rawValue
    @AppStorage(BackdropStyle.transparencyKey) private var transparency = 0.0
    @AppStorage(BackdropStyle.key) private var backdrop = BackdropStyle.glow.rawValue
    @State private var testing = false
    private var accent: Color {
        switch m.s.lightEffect {
        case .fixed: return Color(red: m.s.red, green: m.s.green, blue: m.s.blue)
        default: return defaultAccent
        }
    }
    @ObservedObject var st = StatusModel.shared
    @ObservedObject var m: SettingsModel
    @ObservedObject var fw: FirmwareModel

    private var color: Binding<Color> {
        Binding(get: { Color(red: m.s.red, green: m.s.green, blue: m.s.blue) },
                set: { c in
                    let n = NSColor(c).usingColorSpace(.sRGB) ?? .white
                    let r = Double(n.redComponent), g = Double(n.greenComponent), b = Double(n.blueComponent)
                    // the colour well writes the colour back on redraw: ignore that, so it never forces Fixed colour
                    guard abs(r - m.s.red) > 0.02 || abs(g - m.s.green) > 0.02 || abs(b - m.s.blue) > 0.02 else { return }
                    m.s.red = r; m.s.green = g; m.s.blue = b
                })
    }
    private func volumeOn(_ k: WritableKeyPath<DSSettings, Double>) -> Binding<Bool> {
        Binding(get: { m.s[keyPath: k] >= 0 }, set: { m.s[keyPath: k] = $0 ? 0.5 : -1 })
    }

    var body: some View {
        let _ = language
        // scrolls when the window is smaller than the layout (small screens, resized window)
        GeometryReader { g in
            ScrollView(.vertical) {
                // exactly the window's width (columns stretch or shrink), at least its height; scrolls when shorter
                content.frame(width: g.size.width).frame(minHeight: max(940, g.size.height), alignment: .top)
            }
        }
        .frame(minWidth: 1100, idealWidth: 1180, maxWidth: .infinity, minHeight: 480, idealHeight: 940, maxHeight: .infinity)
        .background(AppBackdrop(style: BackdropStyle(rawValue: backdrop) ?? .glow, accent: accent).ignoresSafeArea())
        .environment(\.colorScheme, AppBackdrop.isLight(transparency) ? .light : .dark)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 14) { lightsCard; ProfilesCard() }.frame(minWidth: 230, maxWidth: 380)
                VStack(spacing: 14) { centre; triggersCard }.frame(maxWidth: .infinity)
                VStack(spacing: 14) { StatusCard(); audioCard; SystemCard(m: m, fw: fw) }.frame(minWidth: 230, maxWidth: 380)
            }
        }
        .padding(.horizontal, 26).padding(.top, 34).padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.theme, accent)
        .tint(accent)
    }

    private var header: some View {
        VStack(spacing: 6) {
            Image(nsImage: Bundle.main.image(forResource: "AppIconImage") ?? NSImage()).resizable()
                .frame(width: 96, height: 96)
                .shadow(color: accent.opacity(0.35), radius: 18, y: 6)
            Text("DualDeck").font(.system(size: 30, weight: .bold))
            Text(L("Seu DualSense no Mac: luzes, gatilhos, testes e firmware")).font(.callout).foregroundStyle(.secondary)
            PadPicker(m: m).padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topTrailing) {
            HStack {
                Button { DonateWindow.show() } label: { Label(L("Apoiar"), systemImage: "heart.fill") }.tint(.pink)
                Button(L("Restaurar padrão")) { m.s = DSSettings() }
            }
        }
    }

    private var centre: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("Seu controle agora")).font(.system(size: 14, weight: .semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .trailing) {
                Toggle(L("Testar controle"), isOn: $testing).toggleStyle(.switch).controlSize(.small)
            }
            ControllerArt(s: m.s, testing: testing || ProcessInfo.processInfo.environment["DS_TESTER_PREVIEW"] != nil)
                .fixedSize(horizontal: false, vertical: true)   // height follows width: never squeezed by the tester rows
                .layoutPriority(1)
                .frame(maxWidth: .infinity)
            if testing || ProcessInfo.processInfo.environment["DS_TESTER_PREVIEW"] != nil {
                HStack(alignment: .center, spacing: 24) {
                    DriftView()
                    VStack(alignment: .leading, spacing: 10) {
                        ValueSlider(icon: "waveform.path", label: L("Vibração forte"), value: $m.s.rumbleStrong)
                        ValueSlider(icon: "waveform", label: L("Vibração suave"), value: $m.s.rumbleSoft)
                        Button { m.s.rumbleStrong = 0; m.s.rumbleSoft = 0 } label: {
                            Label(L("Parar vibração"), systemImage: "stop.fill")
                        }.controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                Text(testing ? L("Aperte os botões, mexa os analógicos e toque no touchpad.") : L("As mudanças valem na hora, inclusive dentro dos jogos."))
            }.font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
        .padding(16)
        .background(CardBackground())
    }

    private var lightsCard: some View {
        Card(kicker: L("Luzes"), title: "") {
            Row(icon: "light.max", label: L("Barra de luz")) {
                Picker("", selection: $m.s.lightEffect) {
                    Text(L("Do jogo")).tag(LightEffect.game)
                    Text(L("Cor fixa")).tag(LightEffect.fixed)
                    Text(L("Arco-íris")).tag(LightEffect.rainbow)
                    Text(L("Bateria")).tag(LightEffect.battery)
                }.labelsHidden().frame(width: 120)
            }
            do {
                if m.s.lightEffect == .fixed {
                    Row(icon: "paintpalette", label: L("Cor")) { ColorPicker("", selection: color, supportsOpacity: false).labelsHidden() }
                }
                HStack(spacing: 8) {
                    ForEach(Array([(0, 0, 1.0), (1.0, 0, 0), (0, 1.0, 0), (1.0, 1.0, 0), (1.0, 0, 1.0), (1.0, 1.0, 1.0)].enumerated()), id: \.offset) { _, c in
                        Circle().fill(Color(red: c.0, green: c.1, blue: c.2)).frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(.primary.opacity(0.15)))
                            .overlay(Circle().strokeBorder(.white, lineWidth: m.s.lightEffect == .fixed && abs(m.s.red - c.0) < 0.02 && abs(m.s.green - c.1) < 0.02 && abs(m.s.blue - c.2) < 0.02 ? 2 : 0))
                            .onTapGesture { m.s.lightEffect = .fixed; m.s.red = c.0; m.s.green = c.1; m.s.blue = c.2 }
                    }
                }.padding(.leading, 24)
            }
            Divider()
            Row(icon: "person.fill", label: L("Luz do jogador")) {
                Picker("", selection: $m.s.playerLEDs) {
                    Text(L("Do jogo")).tag(-1); Text(L("Desligada")).tag(0)
                    ForEach(1...4, id: \.self) { Text("\($0)").tag($0) }
                    Text(L("Todas")).tag(5)
                }.labelsHidden().frame(width: 120)
            }
            Row(icon: "sun.max", label: L("Brilho")) {
                Picker("", selection: $m.s.brightness) {
                    Text(L("Alto")).tag(Brightness.high); Text(L("Médio")).tag(Brightness.medium); Text(L("Baixo")).tag(Brightness.low)
                }.labelsHidden().pickerStyle(.segmented).controlSize(.small).fixedSize()
            }
            Row(icon: "mic.fill", label: L("Luz do microfone")) {
                Picker("", selection: $m.s.micLED) {
                    Text(L("Padrão")).tag(MicLED.game); Text(L("Desligada")).tag(MicLED.off)
                    Text(L("Ligada")).tag(MicLED.on); Text(L("Piscando")).tag(MicLED.pulse)
                }.labelsHidden().frame(width: 120)
            }
        }
    }

    private var triggersCard: some View {
        Card(kicker: L("Gatilhos adaptativos"), title: "") {
            HStack(alignment: .top, spacing: 22) {
                TriggerCard(title: "L2", t: $m.s.left)
                Divider()
                TriggerCard(title: "R2", t: $m.s.right)
            }
        }
    }

    /// Volume slider whose left end means "leave it to the game" (stored as -1).
    private func volume(_ icon: String, _ label: String, _ k: WritableKeyPath<DSSettings, Double>) -> some View {
        let v = Binding(get: { max(-0.1, m.s[keyPath: k]) }, set: { m.s[keyPath: k] = $0 < 0 ? -1 : $0 })
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: icon).foregroundStyle(.secondary).frame(width: 16)
                Text(label).font(.callout)
                Spacer()
                Text(m.s[keyPath: k] < 0 ? L("Do jogo") : "\(Int(m.s[keyPath: k] * 100))%")
                    .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
            }
            Slider(value: v, in: -0.1...1)
        }
    }

    private var audioCard: some View {
        Card(kicker: L("Áudio do controle"), title: "") {
            volume("speaker.wave.2", L("Alto-falante"), \.speakerVolume)
            volume("headphones", L("Fone"), \.headphoneVolume)
            HStack {
                Label(L("Ganho do alto-falante"), systemImage: "dial.high").font(.system(size: 13))
                Spacer()
                Picker("", selection: Binding(get: { m.s.speakerGain ?? -1 }, set: { m.s.speakerGain = $0 < 0 ? nil : $0 })) {
                    Text(L("Padrão")).tag(-1)
                    ForEach(0...7, id: \.self) { Text("\($0)").tag($0) }
                }.labelsHidden().frame(width: 90)
            }
            Label(st.headphones ? L("Fone conectado no controle") : L("Nenhum fone no controle"),
                  systemImage: st.headphones ? "headphones" : "headphones.slash")
                .font(.caption).foregroundStyle(st.headphones ? .primary : .secondary)
            Text(L("No começo da barra, o jogo decide.")).font(.caption).foregroundStyle(.secondary)
        }
    }
}

@MainActor final class SettingsWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    let model: SettingsModel
    let firmware: FirmwareModel
    init(_ o: DualSenseOutput) { model = SettingsModel(o); firmware = FirmwareModel(o) }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(m: model, fw: firmware))
            host.sizingOptions = []   // the window, not the layout, decides the size
            let w = NSWindow(contentViewController: host)
            w.title = "DualDeck"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.contentMinSize = NSSize(width: 1100, height: 480)
            // the full layout when it fits, else the visible screen minus a margin; centred
            let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            w.setContentSize(NSSize(width: min(1180, screen.width - 40), height: min(940, screen.height - 40)))
            w.titleVisibility = .hidden
            w.isOpaque = false
            w.backgroundColor = .clear
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        // a regular app while the window is open: own menu bar ("DualDeck") and Dock icon
        NSApp.setActivationPolicy(.regular)
        AppMenu.install()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { firmware.phase != .updating }   // never close mid-flash

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)   // back to a menu bar app
    }
}


// MARK: - Game profiles, system

struct ProfilesCard: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.automatic.rawValue
    @Environment(\.theme) private var accent
    @ObservedObject var g = GameProfiles.shared
    private let levels: [(String, Double)] = [(L("Off"), 0), (L("Leve"), 0.3), (L("Médio"), 0.6), (L("Forte"), 1)]

    private func menu(_ t: Binding<TriggerSetting>) -> some View {
        let cur = t.wrappedValue.mode == .off ? 0 : t.wrappedValue.strength
        return Menu(levels.min(by: { abs($0.1 - cur) < abs($1.1 - cur) })?.0 ?? L("Off")) {
            ForEach(levels, id: \.0) { l in
                Button(l.0) { t.wrappedValue.mode = l.1 == 0 ? .off : .resistance; if l.1 > 0 { t.wrappedValue.strength = l.1 } }
            }
        }.menuStyle(.borderlessButton).fixedSize()
    }

    var body: some View {
        let _ = language
        Card(kicker: L("Perfis por jogo"), title: "") {
            if g.list.isEmpty {
                Text(L("Adicione um jogo: os gatilhos dele valem sempre que ele estiver na frente."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach($g.list) { $p in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Circle().fill(g.frontApp == p.bundleID ? Color.green : .clear).frame(width: 6, height: 6)
                        Text(p.name).font(.callout.weight(.medium)).lineLimit(1)
                        Spacer()
                        Button { g.list.removeAll { $0.bundleID == p.bundleID } } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Text("L2").font(.caption).foregroundStyle(.secondary); menu($p.left)
                        Spacer()
                        Text("R2").font(.caption).foregroundStyle(.secondary); menu($p.right)
                    }
                }
            }
            Button { g.addFromPanel() } label: { Label(L("Adicionar jogo…"), systemImage: "plus") }
        }
    }
}

struct SystemCard: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.automatic.rawValue
    @AppStorage(BackdropStyle.key) private var backdrop = BackdropStyle.glow.rawValue
    @AppStorage(BackdropStyle.transparencyKey) private var transparency = 0.0
    @AppStorage("alwaysShowIcon") private var alwaysShowIcon = false
    @Environment(\.theme) private var accent
    @ObservedObject var power = PowerManager.shared
    @ObservedObject var m: SettingsModel
    let fw: FirmwareModel
    @State private var login = LoginItem.enabled
    @State private var note: String?

    var body: some View {
        let _ = language
        Card(kicker: L("Sistema"), title: "") {
            Toggle(isOn: Binding(get: { m.eco }, set: { m.setEco($0) })) {
                Label(L("Economia de bateria"), systemImage: "leaf.fill")
            }.toggleStyle(.switch)
            .help(L("Apaga as luzes, desliga os gatilhos, enfraquece a vibração, silencia o alto-falante e desliga o controle após 10 min parado. Ao desativar, tudo volta como estava."))
            Row(icon: "moon.zzz", label: L("Desligar se parado")) {
                Picker("", selection: $power.idleMinutes) {
                    Text(L("Nunca")).tag(0); Text("5 min").tag(5); Text("10 min").tag(10); Text("15 min").tag(15); Text("30 min").tag(30)
                }.labelsHidden().frame(width: 100)
            }
            Toggle(isOn: Binding(get: { login }, set: { LoginItem.set($0); login = LoginItem.enabled })) {
                Label(L("Abrir ao iniciar o Mac"), systemImage: "power.circle")
            }.toggleStyle(.switch)
            HStack {
                Button { note = PowerManager.shared.turnOff() ? nil : L("Só desliga por Bluetooth.") } label: {
                    Label(L("Desligar controle"), systemImage: "power")
                }
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            Toggle(isOn: $alwaysShowIcon) {
                Label(L("Ícone sempre visível"), systemImage: "menubar.rectangle")
            }.toggleStyle(.switch)
            Row(icon: "paintbrush", label: L("Fundo")) {
                Picker("", selection: $backdrop) {
                    ForEach(BackdropStyle.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }.labelsHidden().frame(width: 120).id(language)
            }
            ValueSlider(icon: "circle.lefthalf.filled", label: L("Transparência"), value: $transparency)
            Row(icon: "globe", label: L("Idioma")) {
                Picker("", selection: $language) {
                    Text(L("Automático")).tag(AppLanguage.automatic.rawValue)
                    Text("Português").tag(AppLanguage.pt.rawValue)
                    Text("English").tag(AppLanguage.en.rawValue)
                }.labelsHidden().frame(width: 120)
            }
            NotificationRow()
            Divider()
            FirmwareRow(m: fw)
            Divider()
            UpdateRow()
        }
    }
}

/// Stick drift check: each stick's position at rest against the dead zone.
struct DriftView: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.automatic.rawValue
    @Environment(\.theme) private var accent
    private let deadZone = 0.08

    var body: some View {
        let _ = language
        TimelineView(.animation) { _ in
            let s = InputSnapshot.read() ?? InputSnapshot()
            HStack(spacing: 28) { pad(L("Esquerdo"), s.left); pad(L("Direito"), s.right) }
        }
    }

    private func pad(_ name: String, _ v: CGPoint) -> some View {
        let r = hypot(v.x, v.y)
        let drift = r > deadZone && r < 0.3
        return VStack(spacing: 4) {
            ZStack {
                Circle().strokeBorder(.primary.opacity(0.2))
                Circle().fill(.primary.opacity(0.08)).frame(width: 64 * deadZone * 2 + 6, height: 64 * deadZone * 2 + 6)
                Path { p in p.move(to: CGPoint(x: 32, y: 0)); p.addLine(to: CGPoint(x: 32, y: 64)); p.move(to: CGPoint(x: 0, y: 32)); p.addLine(to: CGPoint(x: 64, y: 32)) }
                    .stroke(.primary.opacity(0.12))
                Circle().fill(accent).frame(width: 8, height: 8).offset(x: v.x * 28, y: -v.y * 28)
            }.frame(width: 64, height: 64)
            Text(name).font(.caption2.bold())
            Text(String(format: "x %+.2f  y %+.2f", v.x, v.y)).font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary)
            Text(drift ? L("Possível drift") : "OK").font(.caption2).foregroundStyle(drift ? .orange : .green)
        }
    }
}


struct UpdateRow: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.automatic.rawValue
    @ObservedObject var u = Updater.shared
    var body: some View {
        let _ = language
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(L("Versão") + " \(u.current)", systemImage: "arrow.triangle.2.circlepath").font(.callout)
                Spacer()
                switch u.phase {
                case .available(let v):
                    Button(L("Instalar") + " \(v)") { Task { await u.install() } }.buttonStyle(.borderedProminent)
                case .checking, .installing:
                    ProgressView().controlSize(.small)
                default:
                    Button(L("Verificar atualizações")) { Task { await u.check() } }
                }
            }
            switch u.phase {
            case .upToDate: Text(L("Você está na versão mais recente.")).font(.caption).foregroundStyle(.green)
            case .installing: Text(L("Baixando e instalando… o app reabre sozinho.")).font(.caption).foregroundStyle(.secondary)
            case .failed(let e): Text(e).font(.caption).foregroundStyle(.red).lineLimit(2)
            default: EmptyView()
            }
        }
    }
}


/// The menu bar shown while the settings window is open.
@MainActor enum AppMenu {
    static func install() {
        guard NSApp.mainMenu?.items.first?.submenu?.title != "DualDeck" else { return }
        let main = NSMenu()
        let app = NSMenu(title: "DualDeck")
        app.addItem(withTitle: L("Apoiar") + "…", action: #selector(AppMenuTarget.donate), keyEquivalent: "").target = AppMenuTarget.shared
        app.addItem(withTitle: L("Verificar atualizações"), action: #selector(AppMenuTarget.update), keyEquivalent: "").target = AppMenuTarget.shared
        app.addItem(.separator())
        app.addItem(withTitle: L("Ocultar DualDeck"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: L("Sair do DualDeck"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem(); appItem.submenu = app; main.addItem(appItem)
        let edit = NSMenu(title: L("Editar"))
        edit.addItem(withTitle: L("Copiar"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Colar"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Selecionar tudo"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem(); editItem.submenu = edit; main.addItem(editItem)
        let win = NSMenu(title: L("Janela"))
        win.addItem(withTitle: L("Minimizar"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: L("Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        win.addItem(withTitle: L("Fechar"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let winItem = NSMenuItem(); winItem.submenu = win; main.addItem(winItem)
        NSApp.mainMenu = main
        NSApp.windowsMenu = win
    }
}

@MainActor final class AppMenuTarget: NSObject {
    static let shared = AppMenuTarget()
    @objc func donate() { DonateWindow.show() }
    @objc func update() { Task { await Updater.shared.check() } }
}


/// Warns when macOS blocks DualDeck's notifications (charge complete, low battery) and opens the settings.
struct NotificationRow: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.automatic.rawValue
    @State private var blocked = false
    var body: some View {
        let _ = language
        Group {
            if blocked {
                HStack {
                    Image(systemName: "bell.slash").foregroundStyle(.orange).frame(width: 16)
                    Text(L("Notificações bloqueadas")).font(.callout)
                    Spacer()
                    Button(L("Ativar")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                    }
                }
            } else {
                HStack {
                    Image(systemName: "bell").foregroundStyle(.secondary).frame(width: 16)
                    Text(L("Notificações")).font(.callout)
                    Spacer()
                    Button(L("Testar")) { App.testNotification() }
                }
            }
        }
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
        }
    }
    private func refresh() async {
        let st = await UNUserNotificationCenter.current().notificationSettings()
        blocked = st.authorizationStatus == .denied
    }
}
