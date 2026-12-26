#!/usr/bin/env python3
"""test.py -- soft_gk with a fake Android (fake_android.c) on a PC: every password handle ever made still opens the lock screen, no wrong
password does, and the auth token has the form KeyMint and the fingerprint services check. Needs docker with dessert-kbuild (gcc, OpenSSL)."""
import hashlib
import hmac
import pathlib
import random
import struct
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
HANDLE_KEY = b'dsrt soft gatekeeper password k\0'       # written down here again on purpose: neither may ever change
TOKEN_KEY = b'dsrt soft gatekeeper authtoken \0'
NOW_MS = 1234567891                                     # fake_android.c's clock
# made by the program of 2026-12-13 for the password "1234"
OLD_HANDLE = bytes.fromhex('0201020304050607080000000000000000090a0b0c0d0e0f10b5387b773daf2785f4725c693ba8da3a3343b60edf9aa15633b87b90b09bc21501')


def sha(key, data):
    return hmac.new(key, data, hashlib.sha256).digest()


def handle(password, user, salt):
    return struct.pack('<BQQQ', 2, user, 0, salt) + sha(HANDLE_KEY, struct.pack('<Q', salt) + password[:256]) + b'\1'


def array(data):
    return struct.pack('<i', -1) if data is None else struct.pack('<i', len(data)) + data + bytes(-len(data) % 4)


def parcelable(body):
    return struct.pack('<ii', 1, len(body) + 4) + body


def enrolled(result):
    return bytes(4) + parcelable(struct.pack('<iiq', 0, 0, struct.unpack_from('<q', result, 1)[0]) + array(result) if result
                                 else struct.pack('<iiq', -1, 0, 0) + array(None))


def verified(challenge, user, good):
    if good:
        mac = sha(TOKEN_KEY, struct.pack('<Bqqq', 0, challenge, user, 0) + struct.pack('>IQ', 1, NOW_MS))
        token = struct.pack('<qqqi', challenge, user, 0, 1) + parcelable(struct.pack('<q', NOW_MS)) + array(mac)
    else:
        token = struct.pack('<qqqi', 0, 0, 0, 0) + parcelable(bytes(8)) + array(b'')
    return bytes(4) + parcelable(struct.pack('<ii', 0 if good else -1, 0) + parcelable(token))


calls, expected = [], []


def call(number, *arguments, status=0, reply=b''):
    words = [str(number)]
    for a in arguments:
        words += a if isinstance(a, tuple) else ('b', '-' if a is None else a.hex() + '.')
    calls.append(' '.join(words))
    expected.append(f'call {number:#x} -> {status} {reply.hex()}')


def verify(stored, password, good, challenge=77):
    user = struct.unpack_from('<q', stored, 1)[0] if good else 0
    call(4, ('i', '10'), ('l', str(challenge)), stored, password, reply=verified(challenge, user, good))


def main():
    counter = 0

    def fake_random():
        nonlocal counter
        value = bytes((counter + i) % 256 + 1 & 255 for i in range(8))
        counter += 8
        return struct.unpack('<Q', value)[0]

    rnd = random.Random(1)
    # the questions every Android service answers, and one that does not exist
    call(0xffffff, reply=struct.pack('<ii', 0, 1))
    call(0xfffffe, reply=bytes(4) + array(b'd877e8a1608a00fd9068bcd7e69ea480a7ea17f0'))
    call(1, reply=bytes(4))
    call(2, ('i', '10'), reply=bytes(4))
    call(5, status=-74)
    # the first password; an empty handle is the same as none
    for password in b'1234', b'', b'x' * 256, b'x' * 300, None:
        for nothing in None, b'':
            user, salt = fake_random(), fake_random()
            call(3, ('i', '0'), nothing, nothing, password, reply=enrolled(handle(password or b'', user, salt)))
    # another password: only with the old one, and the user id stays
    old = handle(b'old', 5555, 1)
    call(3, ('i', '0'), old, b'old', b'new', reply=enrolled(handle(b'new', 5555, fake_random())))
    call(3, ('i', '0'), old, b'olx', b'new', reply=enrolled(None))
    call(3, ('i', '0'), old[:-1], b'old', b'new', reply=enrolled(None))
    # attempts
    verify(OLD_HANDLE, b'1234', True)
    verify(OLD_HANDLE, b'1235', False)
    for n in range(150):
        password = rnd.randbytes(rnd.randrange(1, 250))
        stored = handle(password, rnd.getrandbits(63), rnd.getrandbits(64))
        verify(stored, password, True, rnd.getrandbits(63) * rnd.choice((1, -1)))
        verify(stored, password + b'\0', False)
        verify(stored, password[:-1], False)
        changed = bytearray(stored)
        changed[rnd.choice([*range(17, 57)])] ^= 1 << rnd.randrange(8)      # salt and signature
        verify(bytes(changed), password, False)
    verify(stored + b'\0', password, False)
    verify(stored[:-1], password, False)
    verify(b'', password, False)
    # a call that ends too early is refused, not answered
    call(3, ('i', '1'), status=-61)
    call(4, ('i', '1'), ('l', '2'), stored, status=-61)

    run = subprocess.run(['docker', 'run', '--rm', '-i', '-v', f'{HERE}:/src:ro', '-w', '/tmp', 'dessert-kbuild', 'sh', '-ec',
                          'for f in soft_gk fake_android; do gcc -std=gnu23 -g -O1 -fno-builtin -fsanitize=address,undefined '
                          '-Wall -Wextra -Werror -c /src/$f.c; done; '
                          'gcc -fsanitize=address,undefined soft_gk.o fake_android.o -o test -lcrypto; ./test 2> err || { cat err >&2; exit 1; }; '
                          'grep -q "runtime error" err && { cat err >&2; exit 1; } || true'],
                         input='\n'.join(calls) + '\n', text=True, capture_output=True)
    if run.returncode:
        sys.exit(run.stderr[-3000:] + '\nSOFT_GK_TEST_FAIL')
    got = run.stdout.splitlines()
    wanted = ['threads 0', 'interface android.hardware.gatekeeper.IGatekeeper', 'stable',
              'service android.hardware.gatekeeper.IGatekeeper/default', *expected]
    wrong = [(c, w, g) for c, w, g in zip([''] * 4 + calls, wanted, got) if w != g]
    for c, w, g in wrong[:5]:
        print(f'FAIL {c[:200]}\n  expected {w}\n  got      {g}')
    if wrong or len(got) != len(wanted):
        sys.exit(f'{len(wrong)} of {len(wanted)} wrong, {len(got)} answers\nSOFT_GK_TEST_FAIL')
    print(f'{len(calls)} calls answered as expected\nSOFT_GK_TEST_PASS')


if __name__ == '__main__':
    main()
