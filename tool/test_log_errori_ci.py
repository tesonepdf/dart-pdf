import unittest
from datetime import datetime, timezone

import log_errori_ci as lc


class LogErroriCi(unittest.TestCase):
    def test_identificativo_dal_titolo(self):
        self.assertEqual(
            lc.identificativo('CI 6.346.1102#653 — Test del menu', 'abcdef123'),
            '6.346.1102#653')

    def test_senza_identificativo_si_usa_il_commit(self):
        self.assertEqual(lc.identificativo('Build a comando', 'abcdef123'),
                         'abcdef1')

    def test_nome_file_nella_stessa_forma_dell_app(self):
        name = lc.nome_file('6.346.1102#653', 'Secret scan',
                            datetime(2026, 12, 12, 9, 19, 10,
                                     tzinfo=timezone.utc))
        self.assertEqual(
            name, '6.346.1102#653_20261212-091910_ci-secret-scan_errori.txt')

    def test_riassunto_tiene_gli_errori_e_toglie_gli_orari(self):
        log = '\n'.join([
            '2026-12-12T09:00:00.123Z tutto bene',
            '2026-12-12T09:00:01.123Z ##[error]Process completed with exit '
            'code 1.',
        ])
        errors, tail = lc.riassumi(log)
        self.assertEqual(errors, ['##[error]Process completed with exit code '
                                  '1.'])
        self.assertEqual(tail[0], 'tutto bene')


if __name__ == '__main__':
    unittest.main()
