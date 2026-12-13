# Set PLATFORM and HYBRID_CLOCK_NS externally; use a space-free checkout with ORFS.
HYBRID_PROJECT_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../..)
export DESIGN_NAME = hybrid_core
export VERILOG_FILES = $(addprefix $(HYBRID_PROJECT_ROOT)/rtl/,hybrid_array.sv simt84.sv mx_dot.sv mx_cluster.sv hybrid_core.sv)
export SDC_FILE = $(HYBRID_PROJECT_ROOT)/physical/orfs/core.sdc
# Preliminary single-tier integration trial; unrelated to the abstract stack outline.
export CORE_UTILIZATION = 35
