# NTT-257 timing constraints: LibreLane's default constraints, plus one exception.
source $::env(SCRIPTS_DIR)/base.sdc

# Ring-buffer latches (src/ntt_delay.v) are written while clk is low, so STA
# launches a path from each latch when it opens (clk falling edge) and checks it
# against the next rising edge, half a cycle later, at the register that reads
# the ring one sample early.  That path never carries data: the word written in
# a low phase is the previous sample's (ptr - 1), while the next rising edge
# reads the word of the sample after the current one (ptr + 1).  Rings exist
# only for depths >= 8, so the two never coincide, even when polymul switches
# to its inverse pass (ptr jumps from LOG_N - 1 to 0 and word 1 is read next).
# A mode change or reset moves ptr but also forces en low, so the edge after
# that write is not clocked.  An assertion in src/ntt_delay.v checks this in
# every simulation.  The only other falling-edge launches are the write-data
# registers (wdata_n) that feed those latches, and only those latches: their
# paths to a rising edge also go through the word being written, so the same
# argument applies.  Hold checks are kept, and so are all rising-edge paths
# (wdata -> wdata_n is checked as a half-cycle path, rising to falling).
set_false_path -setup -fall_from [get_clocks $::clock_name] -rise_to [get_clocks $::clock_name]
