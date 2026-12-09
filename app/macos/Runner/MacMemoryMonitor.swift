import Darwin
import Dispatch
import FlutterMacOS
import Foundation

/// Memoria del Mac per l'app: margine disponibile, impronta fisica del
/// processo e avvisi di pressione del sistema.
///
/// Perche' esiste, invece di affidarsi a Flutter o a `os_proc_available_memory`:
/// 1. `os_proc_available_memory()` e' un'API di iOS e su macOS risponde sempre
///    0: il gestore di memoria di Dart non avrebbe nessun margine da leggere.
/// 2. FlutterMacOS non ascolta `DISPATCH_SOURCE_TYPE_MEMORYPRESSURE`, quindi
///    `didHaveMemoryPressure()` non scatta mai quando RAM e swap si riempiono.
/// 3. Il resident set del processo cala quando macOS comprime o manda su disco
///    le pagine di un'app in secondo piano e nasconde il consumo vero
///    (`phys_footprint`) proprio prima che il sistema la metta in pausa.
final class MacMemoryMonitor {
  /// Margine minimo sotto il quale la memoria e' bassa, come su Windows e
  /// Linux: il maggiore fra 256 MiB e il 5% della RAM.
  static let minimumHeadroomBytes: UInt64 = 256 * 1024 * 1024

  /// Livello del kernel (`kern.memorystatus_vm_pressure_level`) da cui la
  /// pressione e' un avviso: 1 normale, 2 avviso, 4 critico.
  static let kernelWarningLevel: Int32 = 2

  private let guardLock = NSLock()
  private var pressureFlag = false
  private var pressureSource: DispatchSourceMemoryPressure?
  private var systemChannel: FlutterBasicMessageChannel?
  private var pressureHandler: (() -> Void)?

  /// Vero fra un avviso (o critico) di pressione e il ritorno alla normalita'.
  var pressureIsActive: Bool {
    guardLock.lock()
    defer { guardLock.unlock() }
    return pressureFlag
  }

  /// Comincia ad ascoltare la pressione di memoria e la gira al canale
  /// `flutter/system`, cosi' ogni `WidgetsBindingObserver.didHaveMemoryPressure()`
  /// e la cache delle immagini di Flutter reagiscono subito.
  func start(binaryMessenger: FlutterBinaryMessenger) {
    let channel = FlutterBasicMessageChannel(
      name: "flutter/system",
      binaryMessenger: binaryMessenger,
      codec: FlutterJSONMessageCodec.sharedInstance())
    start(onPressure: { [weak self] in
      self?.systemChannel?.sendMessage(["type": "memoryPressure"])
    }, keeping: channel)
  }

  /// Ingresso che non ha bisogno di un motore Flutter: lo usano i test per
  /// vedere i segnali di pressione.
  func start(
    onPressure: @escaping () -> Void, keeping channel: FlutterBasicMessageChannel? = nil
  ) {
    stop()
    systemChannel = channel
    pressureHandler = onPressure
    let source = DispatchSource.makeMemoryPressureSource(
      eventMask: [.normal, .warning, .critical], queue: .main)
    source.setEventHandler { [weak self, weak source] in
      guard let self = self, let source = source else { return }
      self.noteEvent(source.data)
    }
    pressureSource = source
    source.resume()
  }

  func stop() {
    pressureSource?.cancel()
    pressureSource = nil
    systemChannel = nil
    pressureHandler = nil
    guardLock.lock()
    pressureFlag = false
    guardLock.unlock()
  }

  deinit { stop() }

  /// Registra un evento di pressione; avvisa solo quando si sale a avviso o
  /// critico, non quando si torna alla normalita'.
  func noteEvent(_ event: DispatchSource.MemoryPressureEvent) {
    let pressured = event.contains(.warning) || event.contains(.critical)
    guardLock.lock()
    pressureFlag = pressured
    let handler = pressureHandler
    guardLock.unlock()
    if pressured { handler?() }
  }

  /// Contenuto della risposta del canale `dev.milanko.dartpdf/memory`.
  func snapshot() -> [String: Any] {
    let installed = ProcessInfo.processInfo.physicalMemory
    return MacMemoryMonitor.describe(
      installedBytes: installed,
      reclaimableBytes: MacMemoryMonitor.reclaimableBytes(installedBytes: installed),
      footprintBytes: MacMemoryMonitor.processFootprintBytes(),
      pressureIsActive: pressureIsActive,
      kernelLevel: MacMemoryMonitor.kernelPressureLevel())
  }

  /// Compone la risposta; separata dalle letture cosi' le soglie si provano.
  static func describe(
    installedBytes: UInt64, reclaimableBytes: UInt64?, footprintBytes: UInt64?,
    pressureIsActive: Bool, kernelLevel: Int32?
  ) -> [String: Any] {
    var reply: [String: Any] = [
      "physicalBytes": Int64(clamping: installedBytes),
      "lowMemory": isLow(
        installedBytes: installedBytes, reclaimableBytes: reclaimableBytes,
        pressureIsActive: pressureIsActive, kernelLevel: kernelLevel),
    ]
    if let reclaimable = reclaimableBytes, reclaimable > 0 {
      reply["availableBytes"] = Int64(clamping: reclaimable)
    }
    if let footprint = footprintBytes, footprint > 0 {
      reply["processRssBytes"] = Int64(clamping: footprint)
    }
    return reply
  }

  static func isLow(
    installedBytes: UInt64, reclaimableBytes: UInt64?, pressureIsActive: Bool,
    kernelLevel: Int32?
  ) -> Bool {
    if pressureIsActive { return true }
    if let level = kernelLevel, level >= kernelWarningLevel { return true }
    if let reclaimable = reclaimableBytes, installedBytes > 0 {
      let floor = max(minimumHeadroomBytes, installedBytes / 20)
      if reclaimable < floor { return true }
    }
    return false
  }

  /// Stima la memoria che macOS puo' liberare senza comprimere ne' scrivere su
  /// disco pagine anonime: libere (che includono le speculative), cache dei file
  /// (`external_page_count`) e pagine purgeable.
  static func reclaimableBytes(installedBytes: UInt64) -> UInt64? {
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    var pageSize: vm_size_t = 0
    guard host_page_size(host, &pageSize) == KERN_SUCCESS, pageSize > 0 else { return nil }
    var stats = vm_statistics64()
    var words = mach_msg_type_number_t(
      MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
    let status: kern_return_t = withUnsafeMutablePointer(to: &stats) { typed in
      typed.withMemoryRebound(to: integer_t.self, capacity: Int(words)) { raw in
        host_statistics64(host, HOST_VM_INFO64, raw, &words)
      }
    }
    guard status == KERN_SUCCESS else { return nil }
    let pages =
      UInt64(stats.free_count) + UInt64(stats.external_page_count)
      + UInt64(stats.purgeable_count)
    let (bytes, overflowed) = pages.multipliedReportingOverflow(by: UInt64(pageSize))
    if overflowed { return installedBytes }
    return installedBytes > 0 ? min(bytes, installedBytes) : bytes
  }

  /// `phys_footprint` del processo (memoria sporca, compressa e su disco): e'
  /// il numero che mostrano Monitoraggio Attivita' e il sistema.
  static func processFootprintBytes() -> UInt64? {
    var info = task_vm_info_data_t()
    var words = mach_msg_type_number_t(
      MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
    let status: kern_return_t = withUnsafeMutablePointer(to: &info) { typed in
      typed.withMemoryRebound(to: integer_t.self, capacity: Int(words)) { raw in
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), raw, &words)
      }
    }
    guard status == KERN_SUCCESS, info.phys_footprint > 0 else { return nil }
    return UInt64(info.phys_footprint)
  }

  /// Livello di pressione del kernel, se la sandbox lo permette.
  static func kernelPressureLevel() -> Int32? {
    var level: Int32 = 0
    var size = MemoryLayout<Int32>.size
    guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0,
      level > 0
    else { return nil }
    return level
  }
}
