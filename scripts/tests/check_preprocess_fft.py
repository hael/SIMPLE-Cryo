"""Check a compiled preprocess_fft using small direct DFTs and a wrong-sign control."""
from cmath import exp
from math import sin, tau
from pathlib import Path
import struct
import subprocess
import sys
import tempfile


def direct(exe, folder, x, y, w, h):
    def write(name, values):
        path = folder / name
        path.write_bytes(struct.pack('<{}f'.format(len(values)), *values))
        return path

    samples = write('input', [sin(.37*i + .2) + .23*(i % 3) for i in range(x*y)])
    values = struct.unpack('<{}f'.format(x*y), samples.read_bytes())
    spectrum = {}
    for k in range(-h//2, h//2):
        for l in range(w//2+1):
            spectrum[l, k % h] = sum(
                values[j*x+i]*exp(-1j*tau*(l*(i-x//2)/x + k*(j-y//2)/y))
                for j in range(y) for i in range(x)) / (x*y)
    full = dict(spectrum)
    for k in range(h):
        for l in range(w//2 + 1, w):
            full[l, k] = spectrum[w-l, -k % h].conjugate()
    out = write('inverse', [sum(v*exp(1j*tau*(l*(i-w//2)/w + k*(j-h//2)/h))
                                for (l, k), v in full.items()).real
                            for j in range(h) for i in range(w)])
    for sign, expected in [(1, 0), (-1, 1)]:
        crop = write('spectrum', [number for k in range(h) for l in range(w//2+1)
                                  for number in (spectrum[l, k].real, sign*spectrum[l, k].imag)])
        command = [exe, str(x), str(y), str(w), str(h), samples, crop, out]
        result = subprocess.run(command, capture_output=True, text=True)
        if result.returncode != expected:
            raise RuntimeError((command, result.stdout, result.stderr))
    print('PASS', x, y, w, h, 'direct transform, inverse and wrong-sign control')


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as tmp:
        for dims in [(10, 8, 10, 8), (14, 10, 8, 6), (8, 12, 6, 8)]:
            direct(Path(sys.argv[1]).resolve(), Path(tmp), *dims)
