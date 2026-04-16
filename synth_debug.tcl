cd {C:/Users/thato/Documents/ECE350/Project}
create_project -force matrix_debug {.vivado_debug} -part xc7a35tcpg236-1
add_files [list \
  {fpga/rtl/matrix_pkg.vhd} \
  {fpga/rtl/matrix_mac.vhd} \
  {fpga/rtl/matrix_core.vhd} \
  {fpga/rtl/spi_matrix_slave.vhd} \
  {fpga/rtl/matrix_processor_top.vhd} \
  {fpga/constraints/matrix_processor_basys3.xdc}]
set_property top matrix_processor_top [current_fileset]
update_compile_order -fileset sources_1
launch_runs synth_1 -jobs 4
wait_on_run synth_1
open_run synth_1
report_utilization -file {.vivado_debug/utilization_synth.rpt}
report_utilization -hierarchical -file {.vivado_debug/utilization_hier.rpt}
exit
