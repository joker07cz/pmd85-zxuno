# Prelozi firmware ZPU a vyrobi rtl/zpu/sdfw_rom.vhd (obsah RAM, ktery je soucasti bitstreamu).
# Spustit po kazde zmene zpu-fw/:   python zpu-fw/build_fw.py
# Potrebuje zpu-elf-gcc 3.4.2 (zpugcc, neni soucasti repozitare): promenna ZPU_GCC = adresar s bin/zpu-elf-gcc.exe.
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
GCC = os.environ.get('ZPU_GCC')
if not GCC:
    sys.exit('chyba: nastavte promennou ZPU_GCC na adresar se zpu-elf-gcc (bin/zpu-elf-gcc.exe)')
OBJ = os.path.join(HERE, 'obj')
ROM_OUT = os.path.join(HERE, '..', 'rtl', 'zpu', 'sdfw_rom.vhd')
RAM_BYTES = 32768          # zpu_host.vhd: ADDR_BITS = 14
STACK_MIN = 1024

# -mno-neg se NEPOUZIVA: s nim tento zpu-elf-gcc sklada negaci spatne (im 1; add; not = -x-2). Instrukci neg
# ZPU nema, ale emuluje ji crt0.s (_neg).
# instrukce, ktere ZPU v zpu_host.vhd nema, nech prekladac nepouziva
ZPUOPTS = ['-mno-poppcrel', '-mno-pushspadd', '-mno-callpcrel', '-mno-byteop', '-mno-shortop', '-mno-div', '-mno-mod']


def run(tool, *args):
    exe = os.path.join(GCC, 'bin', 'zpu-elf-%s.exe' % tool)
    env = dict(os.environ)
    env['PATH'] = os.path.join(GCC, 'bin') + os.pathsep + os.path.join(GCC, 'zpu-elf', 'bin') + os.pathsep + env['PATH']
    r = subprocess.run([exe] + list(args), cwd=HERE, env=env, capture_output=True, text=True)
    sys.stderr.write(r.stderr)
    if r.returncode:
        sys.exit('chyba: zpu-elf-%s %s' % (tool, ' '.join(args)))
    return r.stdout


os.makedirs(OBJ, exist_ok=True)
objs = []
for src in ('crt0.s', 'premain.s'):
    objs.append('obj/' + src[:-2] + '.o')
    run('as', '-o', objs[-1], src)
for src in ('main.c', 'sd.c', 'fat.c', 'p32.c', 'ini.c', 'inifile.c'):
    objs.append('obj/' + src[:-2] + '.o')
    run('gcc', '-I.', '-Os', '-Wall', '-fno-builtin', *ZPUOPTS, '-c', '-o', objs[-1], src)
run('gcc', '-nostartfiles', '-Wl,--relax', '-Os', *ZPUOPTS, '-T', 'standalone_simple.ld', '-o', 'obj/fw.elf', *objs)
run('objcopy', '-O', 'binary', 'obj/fw.elf', 'obj/fw.bin')

sym = {}
for line in run('objdump', '-t', 'obj/fw.elf').splitlines():
    f = line.split()
    if f and f[-1] in ('_romend', '__bss_start__', '__bss_end__'):
        sym[f[-1]] = int(f[0], 16)
free = RAM_BYTES - sym['__bss_end__']
print('kod a data %d B, bss %d B, volno pro zasobnik %d B' %
      (sym['_romend'], sym['__bss_end__'] - sym['__bss_start__'], free))
if free < STACK_MIN:
    sys.exit('chyba: do RAM ZPU se firmware nevejde')

data = open(os.path.join(OBJ, 'fw.bin'), 'rb').read()
data += bytes(-len(data) % 4)
words = ''.join('%d => x"%s",\n' % (i // 4, data[i:i + 4].hex()) for i in range(0, len(data), 4))

with open(os.path.join(HERE, 'rom_prologue.vhd'), encoding='latin-1') as f:
    prologue = f.read().replace('dualportram', 'sdfw_rom')
with open(os.path.join(HERE, 'rom_epilogue.vhd'), encoding='latin-1') as f:
    epilogue = f.read()
with open(ROM_OUT, 'w', encoding='latin-1') as f:
    f.write('-- GENEROVANO skriptem zpu-fw/build_fw.py z zpu-fw/*.c, needitovat\n')
    f.write(prologue + '\n' + words + epilogue)
print('zapsano', os.path.normpath(ROM_OUT))
