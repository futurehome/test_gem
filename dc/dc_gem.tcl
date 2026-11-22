# GEM Step 2 with Design Compiler.
# Target/link library is GEM's own AIG PDK only -- no vendor standard cells.
# $__RAMGEM_SYNC_ instances stay unresolved references (GEM's virtual SRAM),
# which is why they must survive link/compile untouched.
proc env_or {name def} {
  if {[info exists ::env($name)]} { return $::env($name) }
  return $def
}
set TOP        [env_or TOP VX_l2_top]
set IN_DEF     [env_or IN_DEF /home/eda/proj/test_gem/exp_l2/memory_mapped.v]
set OUT_PREFIX [env_or OUT_PREFIX /home/eda/proj/test_gem/dc/l2]

set LIB /home/eda/proj/test_gem/dc/aigpdk.db
set_app_var target_library $LIB
set_app_var link_library "* $LIB"
set_app_var search_path [list . /home/eda/proj/test_gem/dc]
set_app_var sh_continue_on_error false
set_app_var hdlin_keep_signal_name user
file delete -force ./WORK
define_design_lib WORK -path ./WORK

read_file -format verilog $IN_DEF
elaborate $TOP
current_design $TOP
link
# Unresolved RAMGEM references must not be touched or removed.
set ram_cells [get_cells -hier -filter "ref_name =~ *RAMGEM*"]
if {[sizeof_collection $ram_cells] > 0} {
  set_dont_touch $ram_cells
  puts "INFO: protected [sizeof_collection $ram_cells] RAMGEM cells"
}
create_clock -name clk -period 2.0 [get_ports clk]
set_fix_multiple_port_nets -all -buffer_constants
compile_ultra -no_seq_output_inversion -no_autoungroup
optimize_netlist -area
write -format verilog -hierarchy -output ${OUT_PREFIX}_gatelevel.gv
report_area > ${OUT_PREFIX}_area.rpt
puts "DC_DONE"
exit
