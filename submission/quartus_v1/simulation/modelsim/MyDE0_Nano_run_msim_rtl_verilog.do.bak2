transcript on
if {[file exists rtl_work]} {
	vdel -lib rtl_work -all
}
vlib rtl_work
vmap work rtl_work

vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/fpu_pkg.sv}
vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/MyARM_Pipelined.sv}
vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/MySPI.sv}
vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/MyDE0_Nano.sv}
vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/alu.sv}
vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/cmp_align.sv}
vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/div_core.sv}
vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/div_special.sv}
vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/mul_core.sv}
vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/mul_special.sv}
vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/normalize.sv}
vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/packer.sv}
vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/processing_unit.sv}
vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/result_mux.sv}
vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/rounder.sv}
vlog -sv -work work +incdir+/home/john/fpu_project/submission/rtl_v1 {/home/john/fpu_project/submission/rtl_v1/unpacker.sv}

vlog -sv -work work +incdir+/home/john/fpu_project/submission/quartus_v1/../tb_v1 {/home/john/fpu_project/submission/quartus_v1/../tb_v1/tb_MyDE0_Nano.sv}

vsim -t 1ps -L altera_ver -L lpm_ver -L sgate_ver -L altera_mf_ver -L altera_lnsim_ver -L cycloneive_ver -L rtl_work -L work -voptargs="+acc"  tb_MyDE0_Nano

add wave *
view structure
view signals
run -all
