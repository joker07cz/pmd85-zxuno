# Licence and third-party notices

## This project

PMD 85 / Mato core for ZX-Uno. The files written for this project are licensed under the **GNU General Public License,
version 3 or (at your option) any later version** (`GPL-3.0-or-later`); the text is in [LICENSE](LICENSE). Files taken or
derived from other projects keep their own licences, listed below. The bitstream (`.bit` / `.ZX1`) is distributed as a whole
under GPL v3 or later; whoever distributes it has to provide the complete sources and reproduce the notices in this file.

The bitstream contains **no PMD 85 or Mato ROM**. The monitor ROMs are loaded from the SD card and are not part of this
project, although they are included in this repository; see [rom/README.md](rom/README.md). The OSD / placeholder-ROM
font `rom/font6x8.py` was typed in for this project in the common 5x7 dot-matrix style.

The included ROM files `sd_karta/PMD85/monit2A.rom`, `sd_karta/PMD85/monit3.rom` and `sd_karta/MATO/mato-mb.rom` are
separate files for the SD card. They are **not covered by the GPL** or by any other licence
of this project, they belong to their authors and rights holders, and they will be removed at a rights holder's request;
see [sd_karta/ROM.md](sd_karta/ROM.md).

`rtl/cpu8080.v` (the wrapper around TV80, written for this project) is under the MIT licence, see its header.

## Third-party code

| Files here | Origin | Authors | Licence |
|---|---|---|---|
| `rtl/tv80/*` | [hutch31/tv80](https://github.com/hutch31/tv80), reduced to the 8080 and modified | Guy Hutchison; based on T80 by Daniel Wallner | MIT, see (1); T80 notice, see (2) |
| `rtl/PMD85_core.v`, `rtl/i8255.v`, `rtl/i8224.v`, `rtl/i8228.v`, `rtl/keyboard.v` | [PetrM1/PMD85](https://github.com/PetrM1/PMD85) (MiSTer core), modified | PetrM1 (Petr Mrzena) | GPL v2 or later (stated in the header of that core; the individual files have no header); the author confirmed in December 2026 that this project may use them |
| `rtl/K580vi53.v` | MiSTer PMD85 core | (c) 2016 Sorgelig | GPL v3 or later |
| `rtl/saa1099.v` | MiSTer PMD85 core, rewritten in Verilog-2001 | (C) 2016 Sorgelig; based on SAA1099.v by Miguel Angel Rodriguez Jodar and SAASound by Dave Hooper | GPL v2 or later; SAASound notice, see (4) |
| `rtl/scandoubler.v` | derived from `mist_scandoubler.vhd`, largely rewritten | (c) 2015 Till Harbaum, VHDL version by David Banks | GPL v3 or later |
| `ps2_port.v`, `rtl/multiboot.v` | [ZXUNO Spectrum core](https://github.com/mcleod-ideafix/zxuno_spectrum_core) | (c) 2014-2020 ZXUNO association, Miguel Angel Rodriguez Jodar | GPL v3 or later |
| `rtl/zpu/*`, `zpu-fw/rom_prologue.vhd`, `zpu-fw/rom_epilogue.vhd`, `zpu-fw/premain.s`, `zpu-fw/standalone_simple.ld` | ZPU / ZPUFlex | oharboe (Oyvind Harboe), Alastair M. Robinson | FreeBSD (BSD 2-clause), see (3); the three small support files have no header |
| `zpu-fw/fat.c` | derived from minfat | (c) 2005-2007 Dennis van Weeren, 2008-2009 Jakub Bednarski, 2021 Alastair M. Robinson | GPL v3 or later |
| `zpu-fw/crt0.s` | ZPUFlex | (C) 2005 Free Software Foundation | GPL v2 or later, with a linking exception |
| `zpu-fw/p32.c` | written after `Pmd32.cpp` of [GPMD85emu](https://github.com/mborik/GPMD85Emulator) | (c) 2008-2026 Roman Borik, (c) 2011-2026 Martin Borik | MIT, see (5) |
| parts of `libgcc` linked into the firmware | zpu-gcc | GCC project | GPL with the GCC linking exception (assumed for the ZPU helper files, which have no header) |
| `bit2bin`, `Bit2Bin.exe`, `bit2bin.src/*` (build tool, not in the bitstream) | Antonio Villena | (C) 2019-2023 Antonio Villena | GPL v3 |

`rtl/audio_dac.v`, `rtl/fb_capture.v`, `rtl/fb_vga800.v`, `rtl/kb_init.v`, `rtl/csync_bypass.v`, `osd.v`,
`PMD85_ZXUno.v` and the build scripts were written by the author of this project, partly for earlier cores of their own
(no foreign source was found for them); they are under the project licence. `rtl/audio_dac.v`
uses the delta-sigma principle of Xilinx XAPP154. `rtl/i8251.v` and `rtl/dpram.v` were written anew with the same interface.


## Notices

### (1) TV80

```
TV80 8-Bit Microprocessor Core
Based on the VHDL T80 core by Daniel Wallner (jesus@opencores.org)

Copyright (c) 2004 Guy Hutchison (ghutchis@opencores.org)

Permission is hereby granted, free of charge, to any person obtaining a
copy of this software and associated documentation files (the "Software"),
to deal in the Software without restriction, including without limitation
the rights to use, copy, modify, merge, publish, distribute, sublicense,
and/or sell copies of the Software, and to permit persons to whom the
Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included
in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,
TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

### (2) T80 (predecessor of TV80)

```
Copyright (c) 2001-2002 Daniel Wallner (jesus@opencores.org)
All rights reserved

Redistribution and use in source and synthezised forms, with or without
modification, are permitted provided that the following conditions are met:

Redistributions of source code must retain the above copyright notice,
this list of conditions and the following disclaimer.

Redistributions in synthesized form must reproduce the above copyright
notice, this list of conditions and the following disclaimer in the
documentation and/or other materials provided with the distribution.

Neither the name of the author nor the names of other contributors may
be used to endorse or promote products derived from this software without
specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE
LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
POSSIBILITY OF SUCH DAMAGE.
```

### (3) ZPU

```
Copyright 2004-2008 oharboe - Øyvind Harboe - oyvind.harboe@zylin.com

Changes by Alastair M. Robinson, 2013.

The FreeBSD license

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions
are met:

1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above
   copyright notice, this list of conditions and the following
   disclaimer in the documentation and/or other materials
   provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE ZPU PROJECT ``AS IS'' AND ANY
EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A
PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
ZPU PROJECT OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT,
INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT,
STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF
ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

### (4) SAASound

```
Copyright (c) 1998-2004, Dave Hooper <dave@beermex.com>
Copyright (c) 2004-2025, Dave Hooper <dave@beermex.com> + Simon Owen <simon@simonowen.com>
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

- Redistributions of source code must retain the above copyright notice, this
  list of conditions and the following disclaimer.

- Redistributions in binary form must reproduce the above copyright notice,
  this list of conditions and the following disclaimer in the documentation
  and/or other materials provided with the distribution.

- Neither the name Dave Hooper nor the names of its contributors may
  be used to endorse or promote products derived from this software without
  specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR
ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

### (5) GPMD85emu, Pmd32.cpp

```
Copyright (c) 2008-2026 Roman Borik <pmd85emu@gmail.com>
Copyright (c) 2011-2026 Martin Borik <martin@borik.net>

Permission is hereby granted, free of charge, to any person obtaining
a copy of this software and associated documentation files (the "Software"),
to deal in the Software without restriction, including without limitation
the rights to use, copy, modify, merge, publish, distribute, sublicense,
and/or sell copies of the Software, and to permit persons to whom
the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included
in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS
OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL
THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES
OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE,
ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE
OR OTHER DEALINGS IN THE SOFTWARE.
```
