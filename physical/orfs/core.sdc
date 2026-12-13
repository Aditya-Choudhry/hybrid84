if {![info exists ::env(HYBRID_CLOCK_NS)] || ![string is double -strict $::env(HYBRID_CLOCK_NS)] || $::env(HYBRID_CLOCK_NS) <= 0} {
  error "Set HYBRID_CLOCK_NS to the clock period in ns for this trial"
}
create_clock -name core_clk -period $::env(HYBRID_CLOCK_NS) [get_ports clk]
