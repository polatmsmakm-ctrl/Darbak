"""الخطوط المرفقة تغطي العربي واللاتيني. نكمّل باقي المدى بملفات فاضية صحيحة، وإلا أي حرف ناقص يوقف أسماء المربع كله."""
import os, sys
root = sys.argv[1]
def field(n, b): return bytes([n << 3 | 2]) + (bytes([len(b)]) if len(b) < 128 else bytes([len(b) & 127 | 128, len(b) >> 7])) + b
for font in os.listdir(root):
    for a in range(0, 65536, 256):
        r = f"{a}-{a + 255}"
        p = os.path.join(root, font, r + ".pbf")
        if not os.path.exists(p):
            open(p, "wb").write(field(1, field(1, font.encode()) + field(2, r.encode())))
