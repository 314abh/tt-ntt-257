# NTT-257 timing constraints: LibreLane's default constraints, plus one exception.
source $::env(SCRIPTS_DIR)/base.sdc

# Ring-buffer latches (src/ntt_delay.v) are written while clk is low, so STA
# launches a path from each latch when it opens (clk falling edge) and checks it
# against the next rising edge, half a cycle later.  That path never carries
# data: the word written in a low phase is at address ptr - 1 (ptr advanced on
# the edge before), while the next rising edge reads word ptr; ring buffers
# only exist for depths >= 2 (8 in this build), so the two never coincide, and
# the new value is read DEPTH samples later.  A mode change or reset moves ptr
# but also forces en low, so the edge after that write is not clocked.  This is
# checked in every simulation by an assertion in src/ntt_delay.v.  The latches are the only falling-edge launches in
# the design.  Hold checks are kept; wdata -> latch -> flip-flop paths (launched
# on the rising edge) are still checked in full.
set_false_path -setup -fall_from [get_clocks $::clock_name] -rise_to [get_clocks $::clock_name]
