"""Publish a Shields endpoint for the newest published release's exact ZIP."""
import hashlib
import json
import os
import pathlib
import sys
import urllib.error
import urllib.request


def request(url, headers):
    with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=45) as response:
        return json.load(response)


def classify(stats):
    malicious = int(stats.get('malicious', 0))
    suspicious = int(stats.get('suspicious', 0))
    total = sum(int(stats.get(k, 0)) for k in ('malicious', 'suspicious', 'harmless', 'undetected'))
    if not total:
        return 'pending', 'lightgrey'
    if malicious:
        return f'{malicious}/{total}', 'red'
    if suspicious:
        return f'0/{total} ({suspicious} suspicious)', 'orange'
    return f'0/{total}', 'brightgreen'


def run():
    repo = os.environ['GITHUB_REPOSITORY']
    github_headers = {'Authorization': 'Bearer ' + os.environ['GH_TOKEN'], 'Accept': 'application/vnd.github+json', 'User-Agent': 'pshl-badge'}
    releases = []
    page = 1
    while True:
        batch = request(f'https://api.github.com/repos/{repo}/releases?per_page=100&page={page}', github_headers)
        releases.extend(r for r in batch if not r['draft'] and r.get('published_at'))
        if len(batch) < 100:
            break
        page += 1
    if not releases:
        return 'no release', 'lightgrey', 'No published release.', None, None, None
    release = max(releases, key=lambda r: r['published_at'])
    tag = release['tag_name']
    asset = next((a for a in release['assets'] if a['name'] == 'PSReadLine.zip'), None)
    if not asset:
        return 'no artifact', 'lightgrey', 'The newest release has no PSReadLine.zip asset.', tag, None, None
    digest = hashlib.sha256()
    with urllib.request.urlopen(urllib.request.Request(asset['browser_download_url'], headers={'User-Agent': 'pshl-badge'}), timeout=60) as response:
        for chunk in iter(lambda: response.read(65536), b''):
            digest.update(chunk)
    sha = digest.hexdigest()
    report = f'https://www.virustotal.com/gui/file/{sha}'
    if not os.environ.get('VT_API_KEY'):
        return 'no API key', 'lightgrey', 'Configure the VT_API_KEY repository secret.', tag, sha, report
    try:
        data = request(f'https://www.virustotal.com/api/v3/files/{sha}', {'x-apikey': os.environ['VT_API_KEY'], 'Accept': 'application/json', 'User-Agent': 'pshl-badge'})
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return 'not scanned', 'lightgrey', 'No VirusTotal report found. Submit the public release ZIP manually.', tag, sha, report
        return 'unavailable', 'orange', f'VirusTotal returned HTTP {error.code}.', tag, sha, report
    attrs = data['data']['attributes']
    stats = attrs.get('last_analysis_stats') or {}
    message, color = classify(stats)
    return message, color, 'Latest available VirusTotal report (not a fresh rescan or a safety certification).', tag, sha, report


def main():
    output = pathlib.Path(sys.argv[1])
    output.mkdir(parents=True, exist_ok=True)
    try:
        message, color, note, tag, sha, report = run()
    except (OSError, ValueError, KeyError, TypeError) as error:
        # Never publish credentials or exception URLs/headers.
        message, color, note, tag, sha, report = 'unavailable', 'orange', f'Could not retrieve status ({type(error).__name__}).', None, None, None
    badge = {'schemaVersion': 1, 'label': 'VirusTotal', 'message': message, 'color': color, 'namedLogo': 'virustotal', 'logoColor': 'white'}
    (output / 'virustotal.json').write_text(json.dumps(badge, indent=2) + '\n', encoding='utf-8')
    lines = ['# VirusTotal status', '', f'**Result:** {message}', '', note, '', f'**Release:** {tag or "N/A"}', '', f'**SHA-256:** `{sha or "N/A"}`', '']
    if report:
        lines += [f'[Open the exact file report on VirusTotal]({report})', '']
    lines += ['Counts use completed verdicts (malicious, suspicious, harmless, undetected); timeout/error/unsupported results are excluded. Suspicious verdicts are shown separately.', '']
    (output / 'virustotal.md').write_text('\n'.join(lines), encoding='utf-8')
    print(message)


if __name__ == '__main__':
    main()
