import Cocoa
import ObjectiveC
import os

/// Rimedi a runtime per il percorso vsync di Flutter 3.50 su macOS, che dopo un
/// cambio di schermi puo' smettere per sempre di produrre fotogrammi (#1346).
///
/// Il motore perde una richiesta di fotogramma in due modi:
///
/// 1. **Periodo NaN.** `DisplayLinkManager::RegisterDisplayLink` ignora il
///    `CVReturn` di `CVDisplayLinkCreateWithCGDisplay`. Durante la
///    riconfigurazione CoreVideo rifiuta lo schermo (`-6670`) e un link senza
///    schermo da' un periodo indefinito (`timeScale` 0): il motore lo divide
///    comunque e `nominalOutputRefreshPeriod` diventa `0/0 = NaN`. Il ripiego
///    "senza schermo uso un timer" controlla solo `== 0`, quindi con NaN anche il
///    ritardo del timer e' NaN, il `FlutterRunLoop` non esegue mai quel compito e
///    l'`Animator` tiene occupato il suo unico posto: scarta ogni richiesta
///    successiva, anche `PlatformDispatcher.scheduleFrame`. La finestra resta
///    ferma anche se spostandola si ricrea il link, perche' nessuno lo aspetta.
///
///    [install] sostituisce `-[_FlutterDisplayLink nominalOutputRefreshPeriod]`
///    in modo che un periodo non finito o negativo valga 0: il motore lo legge come
///    "nessuno schermo" e sintetizza il vsync con un timer a ritardo zero.
///
/// 2. **Link legato a uno schermo sparito.** Il motore rilega un link solo al
///    cambio di schermo della sua finestra o quando la vista cambia finestra. Uno
///    schermo rienumerato sotto una finestra puo' lasciare il link su un id che non
///    scatta piu', e la richiesta parcheggiata aspetta per sempre. Con piu'
///    finestre il motore manda le richieste di tutte le viste al gestore di una
///    sola (flutter/flutter#142845): una finestra bloccata le ferma tutte.
///
///    [rebindDisplayLinks] fa rilegare il link di ogni finestra al suo schermo
///    attuale, mandando la notifica privata del motore
///    `FlutterDisplayLinkViewDidMoveToWindow` alla vista nascosta
///    `_FlutterDisplayLinkView`: l'unico a ascoltarla e' il suo link.
///
/// Entrambi usano nomi interni del motore (classe, selettore, notifica):
/// verificano cio' che trovano e non fanno niente se il motore cambia forma.
/// Da togliere quando il motore controllera' il CVReturn.
enum DisplayLinkRepair {
  private static let log = Logger(subsystem: "dev.milanko.dartpdf", category: "render")

  private static let linkClassName = "_FlutterDisplayLink"
  private static let linkViewClassName = "_FlutterDisplayLinkView"
  private static let periodSelectorName = "nominalOutputRefreshPeriod"
  private static let movedNotification = Notification.Name("FlutterDisplayLinkViewDidMoveToWindow")

  // Solo thread principale: il motore legge il periodo li' e anche le notifiche
  // di AppKit e il canale arrivano da li'.
  private static var installState = "not-installed"
  private static var clampTotal = 0
  private static var clampRuns = 0
  private static var inClampRun = false
  private static var lastBadPeriod: String?
  private static var lastBadAt: Date?
  private static var rebindTotal = 0
  private static var lastRebindInfo: (at: Date, reason: String, links: Int)?

  /// Sostituisce il getter del periodo del motore con uno che non da' mai NaN.
  /// Si puo' chiamare piu' volte, prima o dopo l'avvio del motore: la modifica
  /// vale per tutta la classe, quindi anche per i link gia' creati.
  static func install() {
    guard installState == "not-installed" else { return }
    guard let linkClass = NSClassFromString(linkClassName) else {
      giveUp("classe \(linkClassName) non trovata")
      return
    }
    let selector = NSSelectorFromString(periodSelectorName)
    guard declares(linkClass, selector), let method = class_getInstanceMethod(linkClass, selector)
    else {
      giveUp("\(linkClassName) non ha \(periodSelectorName)")
      return
    }
    // `- (CFTimeInterval)nominalOutputRefreshPeriod` ha codifica "d16@0:8".
    // Altro vuol dire che il motore e' cambiato e chiamare l'originale con la
    // firma sbagliata sarebbe indefinito.
    guard let encoding = method_getTypeEncoding(method), String(cString: encoding).hasPrefix("d")
    else {
      giveUp("firma inattesa per \(periodSelectorName)")
      return
    }
    typealias Getter = @convention(c) (AnyObject, Selector) -> CFTimeInterval
    let original = unsafeBitCast(method_getImplementation(method), to: Getter.self)
    let replacement: @convention(block) (AnyObject) -> CFTimeInterval = { link in
      DisplayLinkRepair.usable(original(link, selector))
    }
    method_setImplementation(method, imp_implementationWithBlock(replacement))
    installState = "installed"
    log.notice("rimedio del display link installato")
  }

  /// Fa rilegare al suo schermo attuale il display link di ogni finestra di
  /// [windows]. Restituisce quanti link sono stati interpellati.
  @discardableResult
  static func rebindDisplayLinks(in windows: [NSWindow], reason: String) -> Int {
    guard let viewClass = NSClassFromString(linkViewClassName) else {
      log.error(
        "rilegatura saltata (\(reason, privacy: .public)): \(linkViewClassName, privacy: .public) non trovata"
      )
      return 0
    }
    var views: [NSView] = []
    for window in windows {
      guard let root = window.contentViewController?.view ?? window.contentView else { continue }
      gather(root, depth: 0, into: &views) { view in
        // Un link si rilega a uno schermo solo se la sua vista sta in una finestra.
        view.isKind(of: viewClass) && view.window === window
      }
    }
    for view in views {
      NotificationCenter.default.post(name: movedNotification, object: view)
    }
    rebindTotal += views.count
    lastRebindInfo = (Date(), reason, views.count)
    log.notice(
      "rilegatura dei link (\(reason, privacy: .public)): \(views.count, privacy: .public)")
    return views.count
  }

  /// Stato per le istantanee, già adatto al JSON.
  static var status: [String: Any] {
    let now = Date()
    var out: [String: Any] = [
      "install": installState,
      "periodClamps": clampTotal,
      "periodClampEpisodes": clampRuns,
      "clampingNow": inClampRun,
      "rebinds": rebindTotal,
    ]
    if let lastBadPeriod { out["lastClampedPeriod"] = lastBadPeriod }
    if let lastBadAt { out["lastClampAgoMs"] = Int(now.timeIntervalSince(lastBadAt) * 1000) }
    if let info = lastRebindInfo {
      out["lastRebind"] =
        [
          "reason": info.reason, "links": info.links,
          "agoMs": Int(now.timeIntervalSince(info.at) * 1000),
        ] as [String: Any]
    }
    return out
  }

  // MARK: - Dettagli

  /// Lascia passare un periodo valido; uno non finito o negativo diventa 0, la
  /// risposta del motore per "nessuno schermo", gestita correttamente.
  private static func usable(_ period: CFTimeInterval) -> CFTimeInterval {
    if period.isFinite && period >= 0 {
      if inClampRun {
        inClampRun = false
        log.notice("periodo del display link di nuovo valido: \(period, privacy: .public)s")
      }
      return period
    }
    clampTotal += 1
    lastBadPeriod = "\(period)"
    lastBadAt = Date()
    if !inClampRun {
      inClampRun = true
      clampRuns += 1
      // Una volta per episodio: il getter gira a ogni richiesta di vsync.
      log.error(
        "periodo del display link \(period, privacy: .public): uso il vsync a timer (episodio \(clampRuns, privacy: .public))"
      )
    }
    return 0
  }

  private static func giveUp(_ why: String) {
    installState = "skipped: \(why)"
    log.error("rimedio del display link non installato: \(why, privacy: .public)")
  }

  /// Vero se [cls] definisce il selettore da se', non per eredita': cambiare un
  /// metodo ereditato cambierebbe la superclasse.
  private static func declares(_ cls: AnyClass, _ selector: Selector) -> Bool {
    var count: UInt32 = 0
    guard let methods = class_copyMethodList(cls, &count) else { return false }
    defer { free(methods) }
    for index in 0..<Int(count) where method_getName(methods[index]) == selector {
      return true
    }
    return false
  }

  private static func gather(
    _ view: NSView, depth: Int, into out: inout [NSView], where matches: (NSView) -> Bool
  ) {
    if matches(view) { out.append(view) }
    guard depth < 4 else { return }
    for child in view.subviews { gather(child, depth: depth + 1, into: &out, where: matches) }
  }
}
