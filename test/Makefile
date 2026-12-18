# Makefile for cocotb + Icarus Verilog, Tiny Tapeout IHP layout.
#   make                 RTL simulation, latch delay lines (default)
#   make LATCH_MIN=1024  RTL simulation, flip-flop delay lines only
#   make GATES=yes       gate-level simulation of test/gate_level_netlist.v
#   make LOG_N=7         RTL simulation with N = 2^7 = 128 (any of 3..7)
SIM ?= icarus
FST ?= -fst
TOPLEVEL_LANG ?= verilog
SRC_DIR = $(PWD)/../src
PROJECT_SOURCES = project.v ntt_stage.v ntt_delay.v ntt_arith.v ntt_cg.v
LATCH_MIN ?= 8
LOG_N ?= 6

ifneq ($(GATES),yes)

SIM_BUILD = sim_build/rtl_n$(LOG_N)_l$(LATCH_MIN)
VERILOG_SOURCES += $(addprefix $(SRC_DIR)/,$(PROJECT_SOURCES))
COMPILE_ARGS += -DNTT_LATCH_MIN=$(LATCH_MIN) -DNTT_LOG_N=$(LOG_N)

else

SIM_BUILD = sim_build/gl
# the netlist is built with N = 64, so check it against that model
override LOG_N := 6
COMPILE_ARGS += -DGL_TEST
COMPILE_ARGS += -DFUNCTIONAL
COMPILE_ARGS += -DSIM
# Cell models for the PDK in $(PDK) (ihp-sg13cmos5l or ihp-sg13g2)
PDK ?= ihp-sg13cmos5l
PDK_CELL_PREFIX = $(patsubst ihp-%,%,$(PDK))
PDK_LIBS_REF = $(PDK_ROOT)/$(PDK)/libs.ref
VERILOG_SOURCES += $(PDK_LIBS_REF)/$(PDK_CELL_PREFIX)_io/verilog/$(PDK_CELL_PREFIX)_io.v
# Newer PDK versions ship the UDP (user-defined primitive) models in a separate file
VERILOG_SOURCES += $(wildcard $(PDK_LIBS_REF)/$(PDK_CELL_PREFIX)_stdcell/verilog/$(PDK_CELL_PREFIX)_udp.v)
VERILOG_SOURCES += $(PDK_LIBS_REF)/$(PDK_CELL_PREFIX)_stdcell/verilog/$(PDK_CELL_PREFIX)_stdcell.v
# this gets copied in by the GDS action workflow
VERILOG_SOURCES += $(PWD)/gate_level_netlist.v

endif

# the Python model reads the size from this
export NTT_LOG_N := $(LOG_N)
COMPILE_ARGS += -I$(SRC_DIR)
VERILOG_SOURCES += $(PWD)/tb.v
TOPLEVEL = tb
COCOTB_TEST_MODULES = test
# the tests check the RTL against the Python reference model in ../model
export PYTHONPATH := $(PWD)/../model:$(PYTHONPATH)

include $(shell cocotb-config --makefiles)/Makefile.sim
