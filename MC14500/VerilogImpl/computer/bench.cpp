// Copyright (c) 2023 Tholin (89Mods), licensed under the MIT License, see LICENSE
// Modifications Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
// ============================================================================
// bench.cpp -- v1.1
//
// Verilator C++ driver for tb.v (MC14500 "computer").
// Original (v1.0) from 89Mods/misc-computers (MIT licensed); archived as
// archive/bench_v1.0.cpp.
//
// USAGE: built by build.sh together with tb.v. Run ./Vtb from obj_dir/ and
//   pass any tb.v plusargs (see the tb.v header) on the command line.
//
// HISTORY
//   v1.0 -- original: reset for 4 clocks, then toggle clk until $finish.
//   v1.1 -- Verilated::commandArgs() so tb.v can see +plusargs; main loop also
//           stops when tb.v raises its `done` output (clean finish with no
//           Verilator "$finish" banner on stdout). Nothing else changed.
// ============================================================================
#include "Vtb.h"
#include "verilated.h"
#include <iostream>

static Vtb top;

void clocks(int c) {
	for(int i = 0; i < c*2; i++) {
		Verilated::timeInc(1);
		top.clk = !top.clk;
		top.eval();
	}
}

double sc_time_stamp() { return 0; }

int main(int argc, char** argv, char** env) {
	Verilated::commandArgs(argc, argv);   // v1.1: expose +plusargs to tb.v
#ifdef TRACE_ON
	printf("Warning: tracing is ON!\r\n");
	Verilated::traceEverOn(true);
#endif
	top.clk = 0;
	top.rstb = 0;
	clocks(4);
	top.rstb = 1;
	while(!Verilated::gotFinish() && !top.done) {   // v1.1: also stop on tb `done`
		Verilated::timeInc(1);
		top.clk = !top.clk;
		top.eval();
	}
	top.final();
	return 0;
}
