// Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
// ============================================================================
// sim_8bw.cpp -- v1.3
//
// Verilator driver for sim_top (a wrapper of mc14500_top) (the 8bitworkshop top level). It plays the
// part of the 8bitworkshop simulator: toggles clk, holds reset for a few
// clocks, types keys through keycode/keystrobe, and captures the video.
//
// USAGE (built by build.sh; run from the 8bitworkshop folder so that
// mcbasic.hex is found):
//   tb_8bw/obj_dir/Vsim_top [options]
//     +keys=<hex>       bytes to type (contiguous hex digits, e.g. 48490D)
//     +keyfile=<file>   same, from a file (hex digits, whitespace ignored)
//     +keygap=N         idle clocks between a key being taken and the next key
//                       (default 20000 ~ a fast typist at 5 MHz)
//     +keystart=N       clocks before the first key (default 2000000)
//     +idleclks=N       finish after N clocks with no TX byte and no key left
//                       (default 3000000)
//     +maxclks=N        hard stop (default 1900000000)
//     +txhex=<file>     write every byte the board transmitted ("%02x ")
//     +screen=<file>    write the terminal text (30 visible rows x 32 columns)
//     +pctrace=N        print rom_addr for the first N clocks (and every 100000th)
//     +keysync=0|1      1 (default): type the next key only when the keyboard FIFO is
//                       empty (the board takes keys at its own pace, so a long
//                       statement cannot overflow the 32-entry FIFO the way a
//                       paste would); 0: strictly one key per +keygap
//     +ramdump_at=N +ramdump=<file>   write the raw 6116 model array (index value) at clock N
//     +evlog=1          log key / frame-start / TX-byte events with clock numbers (stderr)
//     +ppm=<file>       write the last complete video frame (256x240 PPM)
//   All files are written at the end of the run.
//
// HISTORY
//   v1.0 -- first version.
//   v1.3 -- +keysync (default on), +evlog; sim_top debug outputs for events.
//   v1.2 -- plusarg lookup includes the "=" (+keys used to match +keystart).
//   v1.1 -- debug signals through sim_top.v (hierarchical refs) instead of
//           --public-flat-rw, which stops the gated-clock board from running.
// ============================================================================
#include "Vsim_top.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

static Vsim_top* top;
double sc_time_stamp() { return 0; }

// ---------------------------------------------------------------------------
// plusarg(name, dflt): integer plusarg "+name=N" (decimal), else dflt
static long plusarg(const char* name, long dflt) {
	const char* s = Verilated::commandArgsPlusMatch((std::string(name) + "=").c_str());   // "=" so +keys does not match +keystart
	if (s && *s) { const char* e = strchr(s, '='); if (e) return strtol(e + 1, 0, 10); }
	return dflt;
}
// plusstr(name): string plusarg "+name=text", else ""
static std::string plusstr(const char* name) {
	const char* s = Verilated::commandArgsPlusMatch((std::string(name) + "=").c_str());
	if (s && *s) { const char* e = strchr(s, '='); if (e) return std::string(e + 1); }
	return "";
}
// hexbytes(str): contiguous hex digits (other characters skipped) -> bytes
static std::vector<unsigned char> hexbytes(const std::string& h) {
	std::vector<unsigned char> v; int hi = -1;
	for (char c : h) {
		int d = (c >= '0' && c <= '9') ? c - '0' : (c >= 'a' && c <= 'f') ? c - 'a' + 10 :
		        (c >= 'A' && c <= 'F') ? c - 'A' + 10 : -1;
		if (d < 0) continue;
		if (hi < 0) hi = d; else { v.push_back((unsigned char)(hi * 16 + d)); hi = -1; }
	}
	return v;
}

int main(int argc, char** argv) {
	Verilated::commandArgs(argc, argv);
	top = new Vsim_top;
	
	std::vector<unsigned char> keys = hexbytes(plusstr("keys"));
	std::string kf = plusstr("keyfile");
	if (!kf.empty()) {
		FILE* f = fopen(kf.c_str(), "r");
		if (!f) { fprintf(stderr, "[sim] cannot open %s\n", kf.c_str()); return 2; }
		std::string t; int c; while ((c = fgetc(f)) != EOF) t.push_back((char)c); fclose(f);
		auto k2 = hexbytes(t); keys.insert(keys.end(), k2.begin(), k2.end());
	}
	long keygap = plusarg("keygap", 20000), keystart = plusarg("keystart", 2000000);
	long idlelim = plusarg("idleclks", 3000000), maxclks = plusarg("maxclks", 1900000000L);
	long ramdump_at = plusarg("ramdump_at", 0), halftrace = plusarg("halftrace", 0);
	std::string ramdump = plusstr("ramdump");
	long keysync = plusarg("keysync", 1), pctrace = plusarg("pctrace", 0), evlog = plusarg("evlog", 0);
	std::string txhex = plusstr("txhex"), screen = plusstr("screen"), ppm = plusstr("ppm");

	static unsigned char frame[240][256], last[240][256];
	bool have_frame = false;
	std::vector<unsigned char> txlog;
	size_t ki = 0; long nextkey = keystart; bool key_pending = false;
	unsigned char prev_tog = 0; long idle = 0, clkn = 0;
	int prev_vpos = 0;

	top->clk = 0; top->keycode = 0; top->reset = 1;
	for (int i = 0; i < 8; i++) { top->clk = 0; top->eval(); top->clk = 1; top->eval(); }
	top->reset = 0;

	while (clkn < maxclks) {
		top->clk = 0; top->eval();
		if (halftrace && clkn < halftrace) fprintf(stderr, "H %ld 0 %d %d %d %d %d %d %d %d %d %d\n", clkn, (int)top->dbg_rom_addr, (int)top->dbg_mar, (int)top->dbg_dob, (int)top->dbg_mar_clk, (int)top->dbg_dob_clk, (int)top->dbg_wr_b, (int)top->dbg_data, (int)top->dbg_dia, (int)top->dbg_dib);
		top->clk = 1; top->eval();
		if (halftrace && clkn < halftrace) fprintf(stderr, "H %ld 1 %d %d %d %d %d %d %d %d %d %d\n", clkn, (int)top->dbg_rom_addr, (int)top->dbg_mar, (int)top->dbg_dob, (int)top->dbg_mar_clk, (int)top->dbg_dob_clk, (int)top->dbg_wr_b, (int)top->dbg_data, (int)top->dbg_dia, (int)top->dbg_dib);
		clkn++;
		if (pctrace && (clkn <= pctrace || clkn % 100000 == 0)) fprintf(stderr, "[sim] clk %ld rom_addr %d uart_rx %d\n", clkn, (int)top->dbg_rom_addr, (int)top->dbg_uart_rx);

		// keyboard: the simulator clears keycode[7] when keystrobe is high
		if (evlog && top->keystrobe && (top->keycode & 0x80)) fprintf(stderr, "[sim] clk %ld key %02x taken\n", clkn, top->keycode & 0x7f);
		if (top->keystrobe && (top->keycode & 0x80)) { top->keycode &= 0x7f; key_pending = false; nextkey = clkn + keygap; }
		if (!key_pending && ki < keys.size() && clkn >= nextkey && (!keysync || top->dbg_kf_empty)) {
			top->keycode = 0x80 | keys[ki++]; key_pending = true;
		}

		if (ramdump_at && clkn == ramdump_at && !ramdump.empty()) {
			FILE* f = fopen(ramdump.c_str(), "w");
			for (int a = 0; a < 2048; a++) { top->dbg_ram_addr = a; top->eval(); fprintf(f, "%d %d\n", a, (int)top->dbg_ram_data); }
			fclose(f);
		}
		// video capture
		int h = top->dbg_hpos, v = top->dbg_vpos;
		if (top->dbg_display_on && h < 256 && v < 240) frame[v][h] = (top->rgb & 2) ? 255 : 0;
		if (v < prev_vpos) { memcpy(last, frame, sizeof last); have_frame = true; }
		prev_vpos = v;

		if (evlog && top->dbg_take) fprintf(stderr, "[sim] clk %ld frame start (key taken by RX generator)\n", clkn);
		// TX bytes from the board
		unsigned char tog = top->dbg_tx_tog;
		if (tog != prev_tog) { prev_tog = tog; txlog.push_back(top->dbg_tx_data); idle = 0; if (evlog) fprintf(stderr, "[sim] clk %ld TX byte %02x\n", clkn, top->dbg_tx_data); }
		else idle++;
		if (ki >= keys.size() && !key_pending && idle >= idlelim) break;
	}
	fprintf(stderr, "[sim] finished at clk %ld, %zu TX bytes, %zu of %zu keys typed\n",
	        clkn, txlog.size(), ki, keys.size());

	if (!txhex.empty()) {
		FILE* f = fopen(txhex.c_str(), "w");
		for (unsigned char b : txlog) fprintf(f, "%02x ", b);
		fclose(f);
	}
	if (!screen.empty()) {
		FILE* f = fopen(screen.c_str(), "w");
		unsigned scroll = top->dbg_scroll;
		for (int row = 0; row < 30; row++) {
			char line[33];
			for (int c = 0; c < 32; c++) {
				top->dbg_addr = (row * 32 + c + scroll) & 1023; top->eval();
				unsigned char ch = top->dbg_char;
				line[c] = (ch >= 32 && ch < 127) ? (char)ch : ' ';
			}
			line[32] = 0;
			int e = 31; while (e >= 0 && line[e] == ' ') e--;
			line[e + 1] = 0;
			fprintf(f, "%s\n", line);
		}
		fclose(f);
	}
	if (!ppm.empty() && have_frame) {
		FILE* f = fopen(ppm.c_str(), "wb");
		fprintf(f, "P6\n256 240\n255\n");
		for (int y = 0; y < 240; y++) for (int x = 0; x < 256; x++) {
			unsigned char g = last[y][x];
			unsigned char px[3] = {0, g, 0};
			fwrite(px, 1, 3, f);
		}
		fclose(f);
	}
	top->final();
	delete top;
	return 0;
}
