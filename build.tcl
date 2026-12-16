# Spuštění: xtclsh build.tcl [full|quick]
#   quick (výchozí) = Standard effort + multithreading, překládá jen změněné kroky
#   full            = kompletní rebuild (rerun_all), také Standard effort
# Skript se spouští v adresáři projektu (to zajišťuje build.sh).

set mode "quick"
if {$argc > 0} { set mode [lindex $argv 0] }

set proj "PMD85_ZXUno.xise"
set t0 [clock seconds]

if {$mode eq "props"} {
    # vypise nazvy vlastnosti projektu, napr.:  ./build.sh props | grep -i "effort\|thread"
    project open $proj
    puts [project properties]
    project close
    exit 0
}

proc setprop {name value proc_name} {
    # ISE u neznameho nazvu/hodnoty jen vypise WARNING a nevyhodi chybu -> hodnotu po nastaveni znovu precteme
    if {[catch {project set $name $value -process $proc_name} err]} {
        puts "VAROVANI: vlastnost '$name' ($proc_name) se nepodarilo nastavit: $err"
        return
    }
    if {[catch {set now [project get $name -process $proc_name]} err]} { set now "?" }
    if {$now eq $value} {
        puts "OK: $proc_name / $name = $now"
    } else {
        puts "POZOR: $proc_name / $name chtel jsem '$value', je '$now'"
    }
}

puts "== Otviram projekt $proj (mode: $mode)"
project open $proj

# --- rychlejsi nastaveni (viz cmd_log: puvodne -ol high a -mt off) ---
setprop "Placer Effort Level"                       "Standard" "Map"
setprop "Enable Multi-Threading"                 "2"        "Map"
setprop "Place & Route Effort Level (Overall)"   "Standard" "Place & Route"
setprop "Enable Multi-Threading"                 "2"        "Place & Route"

# Configuration Rate: vychozi 2 MHz (26 MHz dobu do naskoceni obrazu nezkratilo)
setprop "Configuration Rate"                     "2"        "Generate Programming File"

# --- mene reportu (pro build nepotrebne; zkracuje Map a trce) ---
setprop "Generate Detailed MAP Report"           "false"    "Map"
setprop "Report Fastest Path(s) in Each Constraint" "false" "Generate Post-Place & Route Static Timing"
setprop "Number of Paths in Error/Verbose Report" "1"       "Generate Post-Place & Route Static Timing"

# --- vlastni preklad ---
if {$mode eq "full"} {
    set ok [catch {process run "Generate Programming File" -force rerun_all} err]
} else {
    set ok [catch {process run "Generate Programming File"} err]
}

set dt [expr {[clock seconds] - $t0}]
puts "== Hotovo za ${dt} s"

foreach p {"Synthesize - XST" "Translate" "Map" "Place & Route" "Generate Programming File"} {
    if {[catch {set st [process get $p status]}]} { set st "?" }
    puts [format "   %-28s %s" $p $st]
}

project close

if {$ok} {
    puts "CHYBA: $err"
    exit 1
}
exit 0
