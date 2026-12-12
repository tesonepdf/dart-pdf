#!/usr/bin/env python3
"""Manda a note1977/note il log di un flusso GitHub finito male.

Lo lancia il workflow `log-errori-ci.yml` quando CI, Secret scan o una build
finiscono in rosso. Scrive in dart-pdf/log/errori, la stessa cartella dove
l'app manda gli errori del telefono, cosi' tutti gli errori stanno in un posto.

Variabili: GH_TOKEN (legge i log del repo), NOTE_LOG_TOKEN (scrive in note),
REPO, RUN_ID, WORKFLOW, TITLE, SHA, RUN_URL.
"""

import base64
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

NOTE_REPO = 'note1977/note'
FOLDER = 'dart-pdf/log/errori'
MAX_BYTES = 300_000
ID_RE = re.compile(r'\d+\.\d+\.\d+#\d+')
ERR_RE = re.compile(
    r'##\[error\]|\bFAILED\b|\bError\b|Some tests failed|Exception|'
    r'exit code [1-9]', re.I)
STAMP_RE = re.compile(r'^\d{4}-\d\d-\d\dT[\d:.]+Z ')


def identificativo(title, sha):
    """L'identificativo a.ggg.hhmm#N scritto nel titolo, o il commit corto."""
    found = ID_RE.search(title or '')
    return found.group(0) if found else (sha or 'senza-id')[:7]


def slug(name):
    return re.sub(r'[^a-z0-9]+', '-', (name or '').lower()).strip('-')[:40] \
        or 'flusso'


def riassumi(log, tail=250, max_errors=80):
    """Le righe d'errore e le ultime [tail] righe, senza gli orari di GitHub."""
    lines = [STAMP_RE.sub('', line) for line in log.splitlines()]
    errors = [line for line in lines if ERR_RE.search(line)][-max_errors:]
    return errors, lines[-tail:]


def nome_file(ident, workflow, now):
    return f"{ident}_{now.strftime('%Y%m%d-%H%M%S')}_ci-{slug(workflow)}_errori.txt"


def gh(path):
    result = subprocess.run(['gh', 'api', path], capture_output=True,
                            text=True)
    return result.stdout if result.returncode == 0 else ''


def build_report(env):
    repo, run_id = env['REPO'], env['RUN_ID']
    ident = identificativo(env.get('TITLE'), env.get('SHA'))
    out = [
        f'DartPDF {ident}',
        f"Inviato in automatico dalla CI il {datetime.now(timezone.utc).isoformat()}",
        f"Flusso: {env.get('WORKFLOW', '')}",
        f"Commit: {env.get('TITLE', '')}",
        f"Pagina della run: {env.get('RUN_URL', '')}",
        '',
    ]
    jobs_raw = gh(f'repos/{repo}/actions/runs/{run_id}/jobs?per_page=100')
    jobs = json.loads(jobs_raw).get('jobs', []) if jobs_raw else []
    failed = [j for j in jobs if j.get('conclusion') in ('failure', 'timed_out')]
    if not failed:
        out.append('Nessun job fallito trovato (la run potrebbe essere stata '
                   'annullata o rilanciata).')
    for job in failed:
        out.append(f"=== Job: {job['name']} ({job['conclusion']}) ===")
        steps = [s['name'] for s in job.get('steps', [])
                 if s.get('conclusion') == 'failure']
        out.append('Passi falliti: ' + (', '.join(steps) or 'nessuno indicato'))
        notes_raw = gh(f"repos/{repo}/check-runs/{job['id']}/annotations")
        try:
            notes = json.loads(notes_raw) if notes_raw else []
        except ValueError:
            notes = []
        for note in notes:
            if note.get('annotation_level') == 'failure':
                text = (note.get('message') or '')[:1500]
                out.append(f"Errore: {note.get('path', '')}:"
                           f"{note.get('start_line', '')} | {text}")
        errors, tail = riassumi(gh(f"repos/{repo}/actions/jobs/{job['id']}/logs"))
        if errors:
            out += ['', '--- Righe con errori ---'] + errors
        if tail:
            out += ['', '--- Ultime righe del log ---'] + tail
        out.append('')
    text = '\n'.join(out)
    raw = text.encode()
    if len(raw) > MAX_BYTES:
        text = raw[:MAX_BYTES].decode(errors='ignore') + '\n[...tagliato]'
    return ident, text


def upload(token, name, text):
    url = ('https://api.github.com/repos/%s/contents/%s/%s'
           % (NOTE_REPO, FOLDER, urllib.parse.quote(name)))
    body = json.dumps({
        'message': f'Log {name}',
        'content': base64.b64encode(text.encode()).decode(),
        'branch': 'main',
    }).encode()
    request = urllib.request.Request(url, data=body, method='PUT', headers={
        'Authorization': f'Bearer {token}',
        'Accept': 'application/vnd.github+json',
    })
    with urllib.request.urlopen(request, timeout=60) as response:
        return response.status


def main():
    token = os.environ.get('NOTE_LOG_TOKEN', '').strip()
    if not token:
        print('Manca il segreto NOTE_LOG_TOKEN: aggiungilo in Settings > '
              'Secrets and variables > Actions del repo, con un token che '
              'scrive in note1977/note.', file=sys.stderr)
        return 1
    ident, text = build_report(os.environ)
    name = nome_file(ident, os.environ.get('WORKFLOW', ''),
                     datetime.now(timezone.utc))
    try:
        status = upload(token, name, text)
    except urllib.error.HTTPError as error:
        print(f'GitHub ha rifiutato l\'invio: {error.code}', file=sys.stderr)
        return 1
    print(f'Inviato {name} ({status})')
    return 0


if __name__ == '__main__':
    sys.exit(main())
