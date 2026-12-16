# rom/

Bitstream neobsahuje žádné cizí ROM. Do paměti monitoru se syntetizuje jen **náhradní ROM**. 
Ta vypíše, který soubor na SD kartě chybí:

| Soubor | Model | Chybějící soubor na kartě |
|---|---|---|
| `stub_2A.hex` | PMD 85-2A | `/PMD85/monit2A.rom` (4096 B) |
| `stub_3.hex` | PMD 85-3 | `/PMD85/monit3.rom` (8192 B) |
| `stub_mato.hex` | Maťo | `/MATO/mato-mb.rom` (16384 B) |

Vyrábí je `python rom/make_stub.py` s vlastním písmem `font6x8.py` (stejné používá OSD, `make_osd.py`).

Skutečné ROM na kartu jsou ve složce [sd_karta/](../sd_karta/ROM.md); nespadají pod GPL.
