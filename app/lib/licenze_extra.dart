import 'package:flutter/foundation.dart';

/// Aggiunge alla pagina delle licenze quella di LibreOffice, che sta dentro
/// DartPDF Convertitore (app a parte, ma scaricata da DartPDF): la MPL 2.0
/// chiede di citarla e di dire dove sono i sorgenti.
void registraLicenzeExtra() {
  LicenseRegistry.addLicense(() async* {
    yield const LicenseEntryWithLineBreaks(
      ['LibreOffice (in DartPDF Convertitore)'],
      """DartPDF Convertitore usa LibreOffice 25.8 (https://www.libreoffice.org), copyright The Document Foundation e collaboratori, distribuito con la licenza Mozilla Public License 2.0 (https://www.mozilla.org/MPL/2.0/).

Codice sorgente di LibreOffice: https://github.com/LibreOffice/core (ramo libreoffice-25-8). La versione inclusa e' compilata per Android arm64 con la configurazione LibreOfficeAndroidAarch64 e l'NDK 27.2.

Modifiche: i file Java di LibreOfficeKit (pacchetto org.libreoffice.kit) sono inclusi con una sola modifica, in LibreOfficeKit.java: init() accetta un Context invece di un'Activity, per poterla chiamare da un servizio. I file modificati restano sotto la licenza MPL 2.0 e si trovano in https://github.com/tesonepdf/dart-pdf, cartella convertitore/app/src/main/java/org/libreoffice/kit/.

Il resto di DartPDF Convertitore (servizio, protocollo, schermata) e' parte di DartPDF.""",
    );
  });
}
