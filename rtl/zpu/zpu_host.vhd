-- zpu_host.vhd: maly pocitac pro SD kartu: ZPUFlex + RAM s firmwarem (sdfw_rom, vyrabi zpu-fw/build_fw.py).
-- Periferie jsou ve Verilogu (rtl/sd_io.v) na jednoduche sbernici: io_wr / io_rd je puls 1 takt,
-- adresa a data plati s nim a drzi se; periferie odpovi pulsem io_ack (u cteni spolu s io_rdata).
-- ZPU je nastavene bez volitelnych instrukci (emuluje je crt0.s).
-- IMPL_LOADBH / IMPL_STOREBH se zapnout nesmi: ZPUFlex posila bajtove pristupy vzdy mimo vnitrni RAM.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
library work;
use work.zpupkg.all;

entity zpu_host is
    port (
        clk      : in  std_logic;
        reset    : in  std_logic;                      -- aktivni v 1
        io_addr  : out std_logic_vector(7 downto 0);
        io_wr    : out std_logic;
        io_rd    : out std_logic;
        io_wdata : out std_logic_vector(31 downto 0);
        io_rdata : in  std_logic_vector(31 downto 0);
        io_ack   : in  std_logic
    );
end entity;

architecture rtl of zpu_host is
    constant ADDR_BITS : integer := 14;                -- RAM 2^(14+1) = 32 kB (kod, data i zasobnik)

    signal mem_busy     : std_logic;
    signal mem_addr     : std_logic_vector(31 downto 0);
    signal zpu_to_rom   : ZPU_ToROM;
    signal zpu_from_rom : ZPU_FromROM;
begin
    mem_busy <= not io_ack;
    io_addr  <= mem_addr(7 downto 0);

    rom : entity work.sdfw_rom
        generic map (maxAddrBitBRAM => ADDR_BITS)
        port map (clk => clk, from_zpu => zpu_to_rom, to_zpu => zpu_from_rom);

    zpu : zpu_core_flex
        generic map (
            IMPL_MULTIPLY       => false,
            IMPL_COMPARISON_SUB => false,
            IMPL_EQBRANCH       => false,
            IMPL_STOREBH        => false,
            IMPL_LOADBH         => false,
            IMPL_CALL           => false,
            IMPL_SHIFT          => false,
            IMPL_XOR            => false,
            REMAP_STACK         => false,
            EXECUTE_RAM         => false,
            maxAddrBitBRAM      => ADDR_BITS,
            maxAddrBit          => 31
        )
        port map (
            clk                 => clk,
            reset               => reset,
            in_mem_busy         => mem_busy,
            mem_read            => io_rdata,
            mem_write           => io_wdata,
            out_mem_addr        => mem_addr,
            out_mem_writeEnable => io_wr,
            out_mem_hEnable     => open,
            out_mem_bEnable     => open,
            out_mem_readEnable  => io_rd,
            from_rom            => zpu_from_rom,
            to_rom              => zpu_to_rom
        );
end architecture;
