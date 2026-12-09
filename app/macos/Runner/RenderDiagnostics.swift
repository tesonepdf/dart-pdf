import Cocoa
import CoreVideo
import FlutterMacOS
import os

/// Diagnostica del disegno per le finestre che smettono di disegnare (#1346).
///
/// Una build di rilascio non scrive niente da Dart nel log di sistema e non si
/// puo' agganciare: una finestra bloccata non lasciava modo di capire se lo
/// scheduler non aveva chiesto un fotogramma, se l'aveva chiesto e il vsync del
/// motore non rispondeva (un CVDisplayLink morto dopo un cambio di schermi), o se
/// i fotogrammi erano spenti da un ciclo di vita bloccato. Questo registra,
/// con sottosistema `dev.milanko.dartpdf` e categoria `render`:
///
/// - gli eventi di schermo (riconfigurazione CoreGraphics, cambio parametri,
///   cambio di schermo di una finestra, sospensione e risveglio), ognuno seguito
///   da un'istantanea completa quando la situazione si e' assestata;
/// - le istantanee che il cane da guardia di Dart manda quando un fotogramma
///   resta in attesa (`report` sul canale);
/// - un'istantanea a richiesta da **Aiuto ▸ Dump Render State**, voce AppKit, che
///   funziona anche quando ogni vista Flutter e' bloccata; questa va anche negli
///   appunti.
///
/// Un'istantanea unisce la meta' nativa (numero, schermo, visibilita',
/// occlusione e id vista di ogni finestra Flutter; id di ogni schermo e se
/// CoreVideo sa ancora creare un display link) con quella Dart (ciclo di vita,
/// framesEnabled, hasScheduledFrame, tempo dall'ultimo fotogramma). Ogni
/// istantanea va anche in `~/Library/Logs/DartPDF/render-diagnostics.log` nel
/// contenitore dell'app, che sopravvive a una chiusura forzata.
///
/// Guida anche il rimedio di `DisplayLinkRepair.swift`: quando un cambio di
/// schermi si assesta, dopo l'istantanea che registra cosa ha lasciato, il link
/// di ogni finestra viene rilegato al suo schermo attuale. Il cane da guardia di
/// Dart chiede la stessa cosa (`rebindDisplayLinks`) mentre un fotogramma e'
/// fermo.
final class RenderDiagnostics: NSObject {
  static let shared = RenderDiagnostics()

  private static let channelName = "dev.milanko.dartpdf/render_diagnostics"
  /// Il log di sistema tronca i messaggi lunghi: le istantanee si dividono in parti.
  private static let chunkBytes = 800
  private static let eventRing = 24
  private static let fileLimit: UInt64 = 2 * 1024 * 1024

  private let log = Logger(subsystem: "dev.milanko.dartpdf", category: "render")
  private let fileQueue = DispatchQueue(label: "dev.milanko.dartpdf.render-diagnostics")
  private var channel: FlutterMethodChannel?
  private weak var servicesWindow: NSWindow?
  private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
  private var started = false
  private var settleItem: DispatchWorkItem?
  private var activationItem: DispatchWorkItem?
  private var events: [(Date, String)] = []
  private var serial = 0

  /// Collega il canale. Si chiama quando il motore esiste.
  func attach(binaryMessenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "report":
        let reason = args?["reason"] as? String ?? "dart"
        self.note("dart:\(reason)")
        self.emit(reason: reason, dart: args?["dart"] ?? NSNull(), level: .error)
        result(nil)
      case "rebindDisplayLinks":
        result(self.rebind(reason: "dart:\(args?["reason"] as? String ?? "dart")"))
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  /// Installa gli osservatori e la voce del menu Aiuto. [servicesWindow] e' la
  /// finestra nascosta del NIB nell'avvio multi-finestra, esclusa dai controlli.
  func start(servicesWindow: NSWindow?) {
    guard !started else { return }
    started = true
    self.servicesWindow = servicesWindow
    addMenuItem()

    let center = NotificationCenter.default
    watch(center, NSApplication.didChangeScreenParametersNotification) { [weak self] _ in
      self?.displayEvent("screen-parameters-changed")
    }
    watch(center, NSWindow.didChangeScreenNotification) { [weak self] note in
      guard let self = self, let window = note.object as? NSWindow, self.isFlutter(window)
      else { return }
      let screen = Self.displayID(of: window.screen).map { String($0) } ?? "none"
      self.displayEvent("window-\(window.windowNumber)-screen-\(screen)")
    }
    watch(center, NSApplication.didBecomeActiveNotification) { [weak self] _ in
      self?.checkAfterActivation()
    }
    let workspace = NSWorkspace.shared.notificationCenter
    watch(workspace, NSWorkspace.screensDidSleepNotification) { [weak self] _ in
      self?.displayEvent("screens-did-sleep", settle: false)
    }
    watch(workspace, NSWorkspace.screensDidWakeNotification) { [weak self] _ in
      self?.displayEvent("screens-did-wake")
    }
    watch(workspace, NSWorkspace.willSleepNotification) { [weak self] _ in
      self?.displayEvent("system-will-sleep", settle: false)
    }
    watch(workspace, NSWorkspace.didWakeNotification) { [weak self] _ in
      self?.displayEvent("system-did-wake")
    }
    CGDisplayRegisterReconfigurationCallback(
      Self.reconfigured, Unmanaged.passUnretained(self).toOpaque())
  }

  func stop() {
    for (center, token) in tokens { center.removeObserver(token) }
    tokens.removeAll()
    if started {
      CGDisplayRemoveReconfigurationCallback(
        Self.reconfigured, Unmanaged.passUnretained(self).toOpaque())
    }
    started = false
  }

  // MARK: - Eventi

  private static let reconfigured: CGDisplayReconfigurationCallBack = { display, flags, info in
    guard let info = info else { return }
    let owner = Unmanaged<RenderDiagnostics>.fromOpaque(info).takeUnretainedValue()
    let work = { owner.displayChanged(display, flags) }
    if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
  }

  private func displayChanged(_ display: CGDirectDisplayID, _ flags: CGDisplayChangeSummaryFlags) {
    let names: [(CGDisplayChangeSummaryFlags, String)] = [
      (.beginConfigurationFlag, "begin"), (.movedFlag, "moved"), (.setMainFlag, "setMain"),
      (.setModeFlag, "setMode"), (.addFlag, "add"), (.removeFlag, "remove"),
      (.enabledFlag, "enabled"), (.disabledFlag, "disabled"), (.mirrorFlag, "mirror"),
      (.unMirrorFlag, "unMirror"), (.desktopShapeChangedFlag, "desktopShape"),
    ]
    let described = names.filter { flags.contains($0.0) }.map { $0.1 }.joined(separator: ",")
    if flags == .beginConfigurationFlag {
      // Ogni cambio e' preceduto da un "begin": resta solo nell'anello.
      note("display-\(display):begin")
      return
    }
    displayEvent("display-\(display):\(described)")
  }

  private func displayEvent(_ what: String, settle: Bool = true) {
    note(what)
    log.notice("evento di schermo \(what, privacy: .public)")
    guard settle else { return }
    // Una raffica di riconfigurazioni si accorpa: l'istantanea si fa quando
    // l'assetto si e' fermato, cioe' quando un link morto sarebbe gia' stato scelto.
    settleItem?.cancel()
    let item = DispatchWorkItem { [weak self] in
      guard let self = self else { return }
      self.settleItem = nil
      // Prima l'istantanea, che mostra cosa ha lasciato il cambio; poi si
      // ricostruiscono i link per l'assetto finale. L'istantanea aspetta la
      // risposta di Dart (entro 2 s), quindi la rilegatura aspetta anch'essa.
      self.snapshot(reason: "display-settled", level: .default) { [weak self] _, _ in
        self?.rebind(reason: "display-settled")
      }
    }
    settleItem = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: item)
  }

  /// All'attivazione il motore riporta il ciclo di vita a `resumed` se una
  /// finestra e' visibile. Un secondo dopo, una finestra Flutter visibile il cui
  /// lato Dart dice ancora fotogrammi spenti, o che deve ancora un fotogramma,
  /// finisce nel log.
  private func checkAfterActivation() {
    activationItem?.cancel()
    let item = DispatchWorkItem { [weak self] in
      guard let self = self else { return }
      self.activationItem = nil
      guard self.flutterWindows().contains(where: { $0.isVisible && !$0.isMiniaturized })
      else { return }
      self.askDart(reason: "activation-check") { dart in
        guard let dart = dart as? [String: Any] else {
          self.emit(reason: "activation-check-no-dart", dart: dart ?? NSNull(), level: .error)
          return
        }
        let framesOn = dart["framesEnabled"] as? Bool ?? true
        let lifecycle = dart["lifecycleState"] as? String
        let stalled = dart["stalled"] as? Bool ?? false
        let pendingMs = dart["framePendingForMs"] as? Int ?? 0
        if !framesOn || lifecycle != "resumed" || stalled || pendingMs > 2000 {
          self.emit(reason: "activation-check-suspicious", dart: dart, level: .error)
          if stalled || pendingMs > 2000 { self.rebind(reason: "activation-check") }
        }
      }
    }
    activationItem = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: item)
  }

  /// Rilega il display link di ogni finestra Flutter, visibile o no (vedi
  /// `DisplayLinkRepair.rebindDisplayLinks`).
  @discardableResult
  private func rebind(reason: String) -> Int {
    let count = DisplayLinkRepair.rebindDisplayLinks(in: flutterWindows(), reason: reason)
    note("rebind:\(reason):\(count)")
    return count
  }

  private func note(_ what: String) {
    events.append((Date(), what))
    if events.count > Self.eventRing { events.removeFirst(events.count - Self.eventRing) }
  }

  // MARK: - Aiuto ▸ Dump Render State

  private func addMenuItem() {
    guard let mainMenu = NSApp.mainMenu else { return }
    let help =
      NSApp.helpMenu ?? mainMenu.items.first(where: { $0.submenu?.title == "Help" })?.submenu
    guard let help = help else { return }
    let item = NSMenuItem(
      title: "Dump Render State", action: #selector(dumpFromMenu(_:)), keyEquivalent: "")
    item.target = self
    help.addItem(item)
  }

  @objc private func dumpFromMenu(_ sender: Any?) {
    snapshot(reason: "menu", level: .error) { text, file in
      let board = NSPasteboard.general
      board.clearContents()
      board.setString(text, forType: .string)
      let alert = NSAlert()
      alert.messageText = "Render state copied"
      var info =
        "The render diagnostics were copied to the clipboard and written to the system log (subsystem dev.milanko.dartpdf, category render)."
      if let file = file { info += "\n\nThey were also appended to \(file.path)." }
      alert.informativeText = info
      alert.addButton(withTitle: "OK")
      if let file = file {
        alert.addButton(withTitle: "Show in Finder")
        if alert.runModal() == .alertSecondButtonReturn {
          NSWorkspace.shared.activateFileViewerSelecting([file])
        }
      } else {
        alert.runModal()
      }
    }
  }

  // MARK: - Istantanee

  private func snapshot(
    reason: String, level: OSLogType, completion: ((String, URL?) -> Void)? = nil
  ) {
    askDart(reason: reason) { [weak self] dart in
      guard let self = self else { return }
      let text = self.emit(reason: reason, dart: dart ?? "no-reply", level: level)
      completion?(text, self.logFile)
    }
  }

  /// Chiede a Dart la sua meta'. Risponde `nil` dopo 2 s: un isolate Dart che non
  /// risponde alle chiamate di canale e' gia' il risultato.
  private func askDart(reason: String, completion: @escaping (Any?) -> Void) {
    guard let channel = channel else {
      completion(nil)
      return
    }
    var answered = false
    let finish: (Any?) -> Void = { value in
      guard !answered else { return }
      answered = true
      completion(value)
    }
    channel.invokeMethod("snapshot", arguments: ["reason": reason]) { reply in
      if let error = reply as? FlutterError {
        finish("error:\(error.code)")
      } else if let reply = reply, (reply as AnyObject) === FlutterMethodNotImplemented {
        finish("not-implemented")
      } else {
        finish(reply)
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { finish(nil) }
  }

  /// Scrive un'istantanea nel log di sistema (a parti) e nel file; restituisce il JSON.
  @discardableResult
  private func emit(reason: String, dart: Any, level: OSLogType) -> String {
    serial += 1
    let number = serial
    let payload: [String: Any] = [
      "reason": reason,
      "time": ISO8601DateFormatter().string(from: Date()),
      "native": nativeState(),
      "dart": Self.jsonSafe(dart),
    ]
    let text: String
    if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
      let json = String(data: data, encoding: .utf8)
    {
      text = json
    } else {
      text = "{\"reason\":\"\(reason)\",\"error\":\"unserializable\"}"
    }
    let bytes = Array(text.utf8)
    let parts = max(1, (bytes.count + Self.chunkBytes - 1) / Self.chunkBytes)
    for part in 0..<parts {
      let start = part * Self.chunkBytes
      let end = min(bytes.count, start + Self.chunkBytes)
      let chunk = String(decoding: bytes[start..<end], as: UTF8.self)
      log.log(
        level: level,
        "render-state #\(number, privacy: .public) \(reason, privacy: .public) \(part + 1, privacy: .public)/\(parts, privacy: .public) \(chunk, privacy: .public)"
      )
    }
    appendToFile(text)
    return text
  }

  private func nativeState() -> [String: Any] {
    let app = NSApplication.shared
    var online = [CGDirectDisplayID](repeating: 0, count: 16)
    var onlineCount: UInt32 = 0
    CGGetOnlineDisplayList(UInt32(online.count), &online, &onlineCount)
    let now = Date()
    return [
      "isActive": app.isActive,
      "isHidden": app.isHidden,
      "appOcclusionVisible": app.occlusionState.contains(.visible),
      "mainDisplay": Int(CGMainDisplayID()),
      "onlineDisplays": online.prefix(Int(onlineCount)).map { Int($0) },
      "screens": NSScreen.screens.map { describe(screen: $0) },
      "windows": app.windows.filter { isFlutter($0) }.map { describe(window: $0) },
      "displayLinkRepair": DisplayLinkRepair.status,
      "events": events.map { ["what": $0.1, "agoMs": Int(now.timeIntervalSince($0.0) * 1000)] as [String: Any] },
    ]
  }

  private func describe(screen: NSScreen) -> [String: Any] {
    var out: [String: Any] = [
      "frame": Self.rect(screen.frame),
      "backingScale": screen.backingScaleFactor,
      "name": screen.localizedName,
      "maxFps": screen.maximumFramesPerSecond,
    ]
    if let id = Self.displayID(of: screen) {
      out["displayId"] = Int(id)
      out["display"] = Self.probe(display: id)
    }
    return out
  }

  /// Rifa cio' che fa `DisplayLinkManager::RegisterDisplayLink` di Flutter per
  /// questo schermo (ne ignora il CVReturn) e dice se CoreVideo darebbe ora un
  /// link funzionante.
  private static func probe(display id: CGDirectDisplayID) -> [String: Any] {
    var out: [String: Any] = [
      "active": CGDisplayIsActive(id) != 0,
      "online": CGDisplayIsOnline(id) != 0,
      "asleep": CGDisplayIsAsleep(id) != 0,
    ]
    var link: CVDisplayLink?
    let status = CVDisplayLinkCreateWithCGDisplay(id, &link)
    out["linkCreateStatus"] = Int(status)
    if status == kCVReturnSuccess, let link = link {
      let period = CVDisplayLinkGetNominalOutputVideoRefreshPeriod(link)
      if period.timeScale > 0 && (period.flags & CVTimeFlags.isIndefinite.rawValue) == 0 {
        out["nominalPeriodSec"] = Double(period.timeValue) / Double(period.timeScale)
      } else {
        out["nominalPeriodSec"] = "indefinite"
      }
    }
    return out
  }

  private func describe(window: NSWindow) -> [String: Any] {
    var out: [String: Any] = [
      "windowNumber": window.windowNumber,
      "isServicesWindow": window === servicesWindow,
      "isVisible": window.isVisible,
      "isKey": window.isKeyWindow,
      "isMain": window.isMainWindow,
      "isMiniaturized": window.isMiniaturized,
      "isFullScreen": window.styleMask.contains(.fullScreen),
      "occlusionVisible": window.occlusionState.contains(.visible),
      "frame": Self.rect(window.frame),
      "backingScale": window.backingScaleFactor,
    ]
    if let id = Self.displayID(of: window.screen) {
      out["screenDisplayId"] = Int(id)
    } else {
      out["screenDisplayId"] = NSNull()
    }
    if let controller = window.contentViewController as? FlutterViewController {
      out["viewId"] = controller.viewIdentifier
      // La sorgente vsync del motore sta in una `_FlutterDisplayLinkView`
      // nascosta dentro la vista Flutter; si rilega a uno schermo solo mentre e'
      // in una finestra, quindi la sua presenza conta.
      var linkViews = 0
      var linkViewsInWindow = 0
      var flutterViewSize: [Double]?
      Self.walk(controller.view, depth: 0) { view in
        let name = NSStringFromClass(type(of: view))
        if name.contains("DisplayLinkView") {
          linkViews += 1
          if view.window === window { linkViewsInWindow += 1 }
        } else if name == "FlutterView" {
          flutterViewSize = [Double(view.bounds.width), Double(view.bounds.height)]
        }
      }
      out["displayLinkViews"] = linkViews
      out["displayLinkViewsInWindow"] = linkViewsInWindow
      if let size = flutterViewSize { out["flutterViewSize"] = size }
    }
    return out
  }

  // MARK: - Aiuti

  private func watch(
    _ center: NotificationCenter, _ name: Notification.Name,
    _ handler: @escaping (Notification) -> Void
  ) {
    let token = center.addObserver(forName: name, object: nil, queue: .main, using: handler)
    tokens.append((center, token))
  }

  private func isFlutter(_ window: NSWindow) -> Bool {
    window === servicesWindow || window.contentViewController is FlutterViewController
  }

  private func flutterWindows() -> [NSWindow] {
    NSApplication.shared.windows.filter {
      $0 !== servicesWindow && $0.contentViewController is FlutterViewController
    }
  }

  private static func walk(_ view: NSView, depth: Int, _ visit: (NSView) -> Void) {
    visit(view)
    guard depth < 4 else { return }
    for child in view.subviews { walk(child, depth: depth + 1, visit) }
  }

  private static func displayID(of screen: NSScreen?) -> CGDirectDisplayID? {
    guard
      let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    else { return nil }
    return CGDirectDisplayID(number.uint32Value)
  }

  private static func rect(_ rect: NSRect) -> [Double] {
    [
      Double(rect.origin.x), Double(rect.origin.y), Double(rect.size.width),
      Double(rect.size.height),
    ]
  }

  /// I valori del canale arrivano come oggetti Foundation: cio' che il JSON non
  /// puo' portare (NaN, dati tipizzati) diventa stringa invece di far fallire la riga.
  private static func jsonSafe(_ value: Any) -> Any {
    switch value {
    case let dict as [String: Any]: return dict.mapValues(jsonSafe)
    case let list as [Any]: return list.map(jsonSafe)
    case let number as NSNumber:
      let double = number.doubleValue
      return double.isFinite ? number : "\(double)"
    case is String, is NSNull: return value
    default: return "\(value)"
    }
  }

  private lazy var logFile: URL? = {
    guard let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
    else { return nil }
    return library.appendingPathComponent("Logs/DartPDF/render-diagnostics.log")
  }()

  private func appendToFile(_ line: String) {
    guard let url = logFile else { return }
    fileQueue.async {
      let manager = FileManager.default
      try? manager.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      if let size = (try? manager.attributesOfItem(atPath: url.path))?[.size] as? UInt64,
        size > Self.fileLimit
      {
        let previous = url.deletingPathExtension().appendingPathExtension("1.log")
        try? manager.removeItem(at: previous)
        try? manager.moveItem(at: url, to: previous)
      }
      let data = Data((line + "\n").utf8)
      if let handle = try? FileHandle(forWritingTo: url) {
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
      } else {
        try? data.write(to: url)
      }
    }
  }
}
