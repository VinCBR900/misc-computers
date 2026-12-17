// Copyright (c) 2023 Tholin (89Mods), licensed under the MIT License, see LICENSE
// Modifications Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
/*
 * ============================================================================
 * tb.v -- v1.4
 * 
 * Verilator testbench for the MC14500 "computer" (computer.v).
 * By Vincent Crabtree, 2026.  MIT License
 * Date:    Dec 2026
 *
 * Original (v1.0) from 89Mods/misc-computers (MIT licensed): ROM load + UART
 * TX capture. v1.0-v1.3 are archived as archive/tb_v1.0.v .. tb_v1.3.v.
 *
 * USAGE
 *   Build with build.sh (unchanged), then run the model with plusargs. Run
 *   from obj_dir/ (paths are relative to the working directory):
 *       ./Vtb [+rom=<file.txt>] [+hex] [+rxhex=<hexbytes>] [+bitclks=N]
 *             [+rxdelay=N] [+rxgap=N] [+idleclks=N] [+maxclks=N] [+pctrace=N]
 *             [+ram=<file>] [+ramdump=<file>]
 *   No plusargs = exactly the v1.0 behaviour (ROM from ../test.txt, printable
 *   ASCII only, runs until the program executes `nopo 15` (0xF0)).
 *
 *   +rom=<file>     ROM image (assembler .txt output, one hex byte per line).
 *                   Default ../test.txt.
 *   +hex            Print EVERY received TX byte as "%02x " (v1.0 silently
 *                   drops 0 and any byte with bit 7 set).
 *   +rxhex=<hex>    Bytes to feed into UART_rx, as contiguous hex digits,
 *                   e.g. +rxhex=48490D sends 'H' 'I' CR. Max 1024 bytes.
 *   +bitclks=N      clk posedges per RX bit. Default RX_BITCLKS_DEFAULT.
 *   +rxdelay=N      clk posedges between "CPU is polling" and the start bit
 *                   (default 0). Sweep this to test phase sensitivity.
 *   +rxgap=N        extra idle clk posedges after each stop bit (default 0).
 *   +idleclks=N     Finish (clean $finish) after N clk posedges with no TX
 *                   activity once all RX bytes are sent. 0 = off (default).
 *                   Lets `jmp halt` tests end without a wall-clock timeout.
 *   +maxclks=N      Hard cap: finish after N clk posedges. 0 = off.
 *   +ram=<file>     Preload the 2 KB data RAM before reset. File = $readmemh
 *                   text in LOGICAL order (byte 0 = page 0 offset 0 ... byte
 *                   2047 = page 7 offset 255; `@addr` lines allowed). The tb
 *                   applies the board's bit reversal (address bits on the
 *                   MAR shift register and data bits on the DOB register are
 *                   both MSB-first on the 6116) so the program sees the
 *                   bytes where it expects them. Unlisted bytes are 0.
 *   +ramdump=<file> At the clean finish (+idleclks/+maxclks) write the 2 KB data
 *                   RAM to <file> as 2048 hex bytes, one per line, in logical
 *                   order (the inverse of +ram=).
 *   +pctrace=N      Print (stderr) clk count of the first N ROM-address
 *                   changes, for measuring clks per instruction.
 *
 * RX STIMULUS MODEL
 *   Time-based and asynchronous, like a real terminal: a frame is
 *   start(0) + 8 data bits LSB first + stop(1), each bitclks long. Each byte
 *   is only started once the CPU is seen polling the RX pin (PC at a
 *   `ld 10` instruction, ROM byte 0xA1) after the previous frame finished,
 *   so bytes are never sent while the program is busy printing. The start
 *   bit then follows after +rxdelay clks. Because the bit timing is real,
 *   this exercises the rxdelh/rxdel/rxbit NOP delay constants (the
 *   event-driven stimulus used earlier could not).
 *
 * STDOUT/STDERR
 *   stdout carries only the captured TX bytes (so outputs can be diffed).
 *   Diagnostics ("[tb] ...") go to stderr.
 *
 * HISTORY
 *   v1.0 -- original 89Mods testbench (archived).
 *   v1.1 -- MC14500 Tiny BASIC port: UART_rx stimulus, +hex raw
 *           output, plusarg ROM path, +idleclks/+maxclks clean finish via a
 *           new `done` output (bench.cpp stops on it), +pctrace. Default
 *           behaviour unchanged from v1.0. Note: the `nopo 15` ($finish in
 *           computer.v) path still prints Verilator's "Verilog $finish" line.
 *   v1.2 -- +rxhex input limit raised from 256 to 1024 bytes (the
 *           interpreter transcript test sends 462).
 *   v1.3 -- +ram=<file> preloads the data RAM through the 6116 model's
 *           memory array (logical page/offset order, bit reversal applied),
 *           for built-in showcase programs and data-heavy tests.
 *   v1.4 -- +ramdump=<file> writes the RAM contents at the clean finish (to
 *           check stack depth and program-store contents).
 * ============================================================================
 */

module tb(
	input clk,
	input rstb,
	output reg done = 1'b0   // v1.1: bench.cpp stops when this goes high
);

localparam RX_BITCLKS_DEFAULT = 36;

reg [7:0] ROM [32767:0];
string romfile;

initial begin
	for(integer i = 0; i < 32767; i++) begin
		ROM[i] = 0;
	end
	if(!$value$plusargs("rom=%s", romfile)) romfile = "../test.txt";
	$readmemh(romfile, ROM);
end

// v1.3: +ram=<file> -- preload data RAM (logical order -> physical 6116 cell).
// Physical address = {page, bitrev8(offset)}, physical data = bitrev8(byte).
reg [7:0] ram_img [2047:0];
string ramfile;
function automatic [7:0] bitrev8(input [7:0] v);
	bitrev8 = {v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7]};
endfunction
initial begin
	if($value$plusargs("ram=%s", ramfile)) begin
		for(integer i = 0; i < 2048; i++) ram_img[i] = 8'h00;
		$readmemh(ramfile, ram_img);
		for(integer i = 0; i < 2048; i++) begin
			computer.U21_ram.memory[{i[10:8], bitrev8(i[7:0])}] = bitrev8(ram_img[i]);
		end
	end
end

`ifdef TRACE_ON
initial begin
	$dumpfile("tb.vcd");
	$dumpvars(0, tb);
	#1;
end
`endif

wire [14:0] rom_addr;
wire [7:0] rom_val = ROM[rom_addr];
wire UART_tx;
wire UART_clk;
reg UART_rx = 1'b1;

/*
 * Run-time options
 */
reg hexmode;
integer bit_clks;
integer rx_delay;
integer rx_gap;
integer idle_limit;
integer max_clks;
integer pctrace_n;

initial begin
	hexmode = $test$plusargs("hex");
	if(!$value$plusargs("bitclks=%d", bit_clks)) bit_clks = RX_BITCLKS_DEFAULT;
	if(!$value$plusargs("rxdelay=%d", rx_delay)) rx_delay = 0;
	if(!$value$plusargs("rxgap=%d", rx_gap)) rx_gap = 0;
	if(!$value$plusargs("idleclks=%d", idle_limit)) idle_limit = 0;
	if(!$value$plusargs("maxclks=%d", max_clks)) max_clks = 0;
	if(!$value$plusargs("pctrace=%d", pctrace_n)) pctrace_n = 0;
end

/*
 * UART TX capture (v1.0 logic; +hex adds raw output)
 */
reg receiving = 0;
reg [7:0] rec_buff = 0;
reg [3:0] uart_ctr = 0;

wire [7:0] next_rec_buff = {UART_tx, rec_buff[7:1]};

always @(posedge UART_clk) begin
	if(!receiving) begin
		receiving <= 1'b1;
		uart_ctr <= 4'h0;
		rec_buff <= 8'h00;
		if(UART_tx) $display("Invalid start bit on UART.");
	end else begin
		uart_ctr <= uart_ctr + 1'b1;
		rec_buff <= next_rec_buff;
		if(uart_ctr == 8) begin
			receiving <= 1'b0;
			if(hexmode) begin
				$write("%02x ", rec_buff);
				$fflush();
			end else if(!rec_buff[7] && rec_buff != 0) begin
				$write("%c", rec_buff);
				$fflush();
			end
		end
	end
end

/*
 * UART RX stimulus
 */
reg [7:0] rx_bytes [1023:0];
integer rx_n = 0;          // bytes to send
integer rx_idx = 0;        // next byte to send
string rxs;

function automatic [3:0] hexval(input [7:0] c);
	reg [7:0] t;
	begin
		if(c >= "0" && c <= "9") t = c - "0";
		else if(c >= "a" && c <= "f") t = c - "a" + 8'd10;
		else if(c >= "A" && c <= "F") t = c - "A" + 8'd10;
		else t = 8'd0;
		hexval = t[3:0];
	end
endfunction

initial begin
	if($value$plusargs("rxhex=%s", rxs)) begin
		rx_n = rxs.len() / 2;
		if(rx_n > 1024) rx_n = 1024;
		for(integer j = 0; j < rx_n; j++) begin
			rx_bytes[j] = {hexval(rxs.getc(2 * j)), hexval(rxs.getc(2 * j + 1))};
		end
	end
end

localparam RX_WAIT = 2'd0, RX_DLY = 2'd1, RX_SEND = 2'd2, RX_GAP = 2'd3;
reg [1:0] rx_st = RX_WAIT;
integer rx_cnt = 0;
integer rx_bitn = 0;
reg [9:0] rx_frame = 10'h3FF;
wire cpu_polling = (rom_val == 8'hA1);   // PC is at `ld 10` (UART_rx read)

always @(posedge clk) begin
	if(!rstb) begin
		rx_st <= RX_WAIT;
		UART_rx <= 1'b1;
		rx_idx <= 0;
	end else begin
		case(rx_st)
			RX_WAIT: begin
				if(rx_idx < rx_n && cpu_polling) begin
					rx_cnt <= rx_delay;
					rx_st <= RX_DLY;
				end
			end
			RX_DLY: begin
				if(rx_cnt <= 0) begin
					rx_frame <= {1'b1, rx_bytes[rx_idx], 1'b0};
					rx_bitn <= 0;
					rx_cnt <= bit_clks - 1;
					UART_rx <= 1'b0;                  // start bit
					rx_st <= RX_SEND;
				end else rx_cnt <= rx_cnt - 1;
			end
			RX_SEND: begin
				if(rx_cnt <= 0) begin
					if(rx_bitn == 9) begin             // stop bit finished
						UART_rx <= 1'b1;
						rx_idx <= rx_idx + 1;
						rx_cnt <= rx_gap;
						rx_st <= RX_GAP;
					end else begin
						rx_bitn <= rx_bitn + 1;
						UART_rx <= rx_frame[rx_bitn + 1];
						rx_cnt <= bit_clks - 1;
					end
				end else rx_cnt <= rx_cnt - 1;
			end
			RX_GAP: begin
				if(rx_cnt <= 0) rx_st <= RX_WAIT;
				else rx_cnt <= rx_cnt - 1;
			end
		endcase
	end
end

/*
 * Clean finish (+idleclks / +maxclks) and PC trace (+pctrace)
 */
// v1.4: +ramdump=<file> -- logical-order dump of the data RAM (inverse of +ram=)
string ramdumpfile;
integer dump_fd;
task automatic dump_ram();
	if($value$plusargs("ramdump=%s", ramdumpfile)) begin
		dump_fd = $fopen(ramdumpfile, "w");
		for(integer i = 0; i < 2048; i++)
			$fwrite(dump_fd, "%02x\n", bitrev8(computer.U21_ram.memory[{i[10:8], bitrev8(i[7:0])}]));
		$fclose(dump_fd);
	end
endtask

integer clk_count = 0;
integer idle_count = 0;
integer pc_changes = 0;
reg [14:0] prev_addr = 15'h7FFF;
reg prev_uart_clk = 1'b0;

wire rx_busy = (rx_st == RX_DLY) || (rx_st == RX_SEND) || (rx_st == RX_GAP);
wire tx_busy = receiving;

always @(posedge clk) begin
	if(rstb) begin
		clk_count <= clk_count + 1;
		prev_uart_clk <= UART_clk;

		if(rom_addr != prev_addr) begin
			prev_addr <= rom_addr;
			pc_changes <= pc_changes + 1;
			if(pc_changes < pctrace_n) $fwrite(32'h80000002, "[tb] pc#%0d clk %0d addr %0d\n", pc_changes, clk_count, rom_addr);
		end

		if((UART_clk != prev_uart_clk) || rx_busy || tx_busy || rx_idx < rx_n) idle_count <= 0;
		else idle_count <= idle_count + 1;

		// done (not $finish) so Verilator's own "- tb.v:N: Verilog $finish"
		// banner never lands on stdout and outputs stay diffable.
		if(!done && idle_limit != 0 && idle_count >= idle_limit) begin
			$fwrite(32'h80000002, "[tb] finish: idle for %0d clks (at clk %0d)\n", idle_count, clk_count);
			dump_ram();
			done <= 1'b1;
		end
		if(!done && max_clks != 0 && clk_count >= max_clks) begin
			$fwrite(32'h80000002, "[tb] finish: +maxclks reached (clk %0d)\n", clk_count);
			dump_ram();
			done <= 1'b1;
		end
	end
end

computer computer(
	.rom_addr(rom_addr),
	.rom_val(rom_val),
	.UART_tx(UART_tx),
	.UART_clk(UART_clk),
	.UART_rx(UART_rx),
	.rst(rstb),
	.clk(clk)
);

endmodule
