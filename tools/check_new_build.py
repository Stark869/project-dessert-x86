#!/usr/bin/env python3
"""check_new_build.py [BUILD]: has Google released a newer Googlebook OS than the one Dessert uses (lapis/BUILD)?

Asks, at the same time:
  Google's list of recovery images    what a user can download; the answer that counts
  Google's update server              what a Googlebook would be offered; often knows a build days earlier. Needs lapis/parts and docker
                                      (tools/ota_check.py)
  cros.tech                           not Google's: the other Googlebooks get the same system, sometimes before ours
With BUILD, a number you heard of: is its recovery image on Google's server? Downloads a few pages, no images. DESSERT_RECOVERY_CATALOG is
another address for the list. Ends with status 0; the last lines say what there is to do.
"""
import concurrent.futures
import json
import os
import pathlib
import re
import subprocess
import sys
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOG = os.environ.get('DESSERT_RECOVERY_CATALOG') or 'https://dl.google.com/dl/edgedl/device/recovery/production_recovery.json'
IMAGE = 'https://dl.google.com/device/recovery/{board}-user/{build}/recovery.zip'
CROS_TECH = 'https://cros.tech'
VERSION = r'CL[0-9A-Z]+\.\d+\.\d+\.R\d+'


def ask(url, method='GET'):
    request = urllib.request.Request(url, method=method, headers={'User-Agent': 'dessert86-check/2'})
    return urllib.request.urlopen(request, timeout=25)


def page(url):
    with ask(url) as answer:
        return answer.read().decode(errors='replace')


def image_size(url):
    """bytes, or None when it is not there"""
    try:
        with ask(url, 'HEAD') as answer:
            return int(answer.headers.get('Content-Length') or 0)
    except urllib.error.HTTPError as e:
        if e.code in (403, 404, 410):
            return None
        raise


def catalog(board):
    """[(build, channel, date, version, url)]"""
    found = []
    for entry in json.loads(page(CATALOG)):
        build, _, version = (entry.get('buildidentifier') or '').partition('_')
        if entry.get('device') == board and build.isdigit():
            found.append((int(build), entry.get('channel', '?'), entry.get('dateupdated', '?'), version, entry.get('url', '?')))
    return found


def update_server():
    """(build, text), or None without an offer"""
    parts = ROOT / 'lapis/parts'
    if not (parts / 'vendor_a.img').exists():
        raise OSError('lapis/parts is not there: ./build.sh makes it')
    run = subprocess.run([sys.executable, '-I', str(ROOT / 'tools/ota_check.py'), '--from', str(parts)], capture_output=True, text=True)
    if run.returncode == 1:
        return None
    offer = dict(line.split('=', 1) for line in run.stdout.splitlines() if '=' in line)
    build = re.search(r'/(\d+):', offer.get('OTA_POST', ''))
    if not build:
        raise OSError((run.stderr.strip().splitlines() or ['no answer'])[-1])
    return int(build[1]), f"{offer['OTA_POST']} ({offer.get('OTA_TYPE', '?')}, {int(offer.get('OTA_SIZE') or 0) / 1e6:.0f} MB)"


def other_boards(board):
    """[(board, build, version)] of all Googlebooks that cros.tech knows; ours first"""
    names = sorted(set(re.findall(r'href="/googlebook/([a-z0-9_-]+)/"', page(CROS_TECH + '/googlebooks/'))), key=lambda name: (name != board, name))

    def one(name):
        text = page(f'{CROS_TECH}/googlebook/{name}/')
        build, version = re.search(r'Build (\d{7,9})\b', text), re.search(VERSION, text)
        return name, int(build[1]) if build else 0, version[0] if version else 'no version'
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        return list(pool.map(one, names))


def main(heard_of):
    ours = dict(re.findall(r'^(\w+)=(.*)$', (ROOT / 'lapis/BUILD').read_text(), re.M))
    board, build = ours['BOARD'], int(ours['BUILD_ID'])
    print(f"Dessert uses {board} {build} ({ours['VERSION']})")
    pool = concurrent.futures.ThreadPoolExecutor(8)
    jobs = {'image': pool.submit(image_size, ours['URL']), 'catalog': pool.submit(catalog, board), 'server': pool.submit(update_server),
            'boards': pool.submit(other_boards, board)}
    if heard_of:
        jobs['heard'] = pool.submit(image_size, IMAGE.format(board=board, build=heard_of))

    def result(name, title):
        """prints the title; None after an error"""
        try:
            value = jobs[name].result()
        except (OSError, ValueError, KeyError) as e:
            print(f'{title}: could not ask ({e})')
            return None
        print(f'{title}:', end=' ')
        return value if value is not None else ''

    released, offered, elsewhere = set(), set(), []
    size = result('image', 'Its recovery image')
    if size is not None:
        print(f'still there, {size / 1e9:.1f} GB' if size != '' else f"GONE from {ours['URL']}: new builds of Dessert need a copy")
    entries = result('catalog', "Google's list")
    if entries is not None:
        print('' if entries else f'nothing for {board}')
        for number, *rest in entries:
            print(f'  {number} ' + ' '.join(rest))
            released.add(number)
    offer = result('server', "Google's update server")
    if offer is not None:
        print(offer[1] if offer else 'nothing newer than lapis/parts')
        if offer:
            offered.add(offer[0])
    boards = result('boards', 'cros.tech')
    if boards is not None:
        print()
        for name, number, version in boards:
            print(f'  {name:12} {number or "?"} {version}' + ('  NEWER' if number > build else ''))
            if number > build:
                (released.add(number) if name == board else elsewhere.append(number))
    if heard_of:
        size = result('heard', f'Build {heard_of}')
        if size is not None:
            print(f'it is there, {size / 1e9:.1f} GB' if size != '' else 'not on the server')
            if size != '':
                released.add(heard_of)

    print()
    released = sorted(n for n in released if n > build)
    early = sorted(n for n in offered if n > build and n not in released)
    if released:
        print(f'NEWER: {", ".join(map(str, released))}. What to do (porting.md):\n'
              '  1. its BUILD_ID, VERSION and URL into lapis/BUILD, then ./build.sh, which makes lapis/parts\n'
              '  2. tools/port_build.sh --isa: do our changes still fit? changes nothing\n'
              '  3. tools/port_build.sh --write --product, and sh tools/test_port_scripts.sh')
    for number in early:
        print(f'SOON: {number} is only on the update server. tools/ota_apply.py makes lapis/parts-{number} from it, to try our changes on; '
              'for a release\n  its recovery image has to be on the list, for the URL in lapis/BUILD')
    for number in sorted(set(elsewhere) - set(released) - set(early)):
        print(f'SOON: other Googlebooks have {number}. Is it there for ours?  tools/check_new_build.py {number}')
    if not released and not early and not elsewhere:
        print(f'Nothing newer than {build}.')


if __name__ == '__main__':
    if len(sys.argv) > 2 or any(not a.isdigit() for a in sys.argv[1:]):
        sys.exit(__doc__)
    main(int(sys.argv[1]) if sys.argv[1:] else None)
