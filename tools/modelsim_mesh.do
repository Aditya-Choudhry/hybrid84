onerror {quit -force -code 1}
set root [file normalize $env(HYBRID84_ROOT)]
if {![file exists work/_info]} { vlib work }
vmap work work
set files {}
foreach name {hybrid_array simt84 mx_dot mx_cluster hybrid_core} {
    lappend files [file join $root rtl ${name}.sv]
}
foreach name {mx_mesh_tb modelsim_mesh_demo} {
    lappend files [file join $root tests ${name}.sv]
}
eval vlog -sv -timescale 1ns/1ps $files
vsim -t 1ps -onfinish stop work.modelsim_mesh_demo
if {!$env(HYBRID84_BATCH)} {
    view wave
    set top sim:/modelsim_mesh_demo
    set tb $top/bench
    add wave -divider "RAM and dispatch"
    foreach sig {clk rst ticks start busy done host_valid host_ready host_space host_bank host_index} {
        add wave -radix unsigned $tb/$sig
    }
    add wave -divider "Tiles (bits 3..0 = T11 T10 T01 T00)"
    foreach sig {weight_load tile_accept tile_store} { add wave -radix binary $top/$sig }
    add wave -divider "Signed result"
    add wave -radix decimal $top/result_lane0 $top/first_result
    add wave $top/first_result_seen
}
run -all
if {$env(HYBRID84_BATCH)} { quit -force -code 0 }
wave zoom range 600ns 1050ns
