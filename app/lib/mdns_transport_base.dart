/// Il canale su cui si fanno le domande "chi e' una stampante?" alla rete
/// locale (mDNS, quello di Bonjour e AirPrint). Sui sistemi senza socket (web)
/// non c'e'.
abstract class MdnsTransport {
  /// Manda un messaggio mDNS a tutta la rete locale.
  void send(List<int> data);

  /// I messaggi che tornano.
  Stream<List<int>> get messages;

  Future<void> close();
}
