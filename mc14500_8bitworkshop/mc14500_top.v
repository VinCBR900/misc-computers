/*
 * ============================================================================
 * mc14500_top.v -- v0.3
 *
 * 8bitworkshop (https://8bitworkshop.com, Verilog platform) top level for the
 * MC14500 "computer" (89Mods/misc-computers, MC14500/VerilogImpl/computer)
 * running the MC14500 Tiny BASIC interpreter (MC14500/ASM/interp/mcbasic.asm,
 * ROM image mcbasic.hex). The CPU board is the gate-level 74xx design, not a
 * behavioural stand-in; only this file's ROM ($readmemh), terminal, keyboard
 * and video parts are simulation-environment glue.
 *
 * USAGE
 *   Open the project in 8bitworkshop (Verilog platform), main file
 *   mc14500_top.v, and press Run. Click the display and type: the
 *   interpreter echoes every key to the 32x30 green-on-black terminal.
 *   Example session (type each line then Enter):
 *       10 PRINT "HELLO"
 *       20 GOTO 10      (the loop is slow: one pass takes ~24 000 clocks)
 *       RUN
 *   Lower case is converted to upper case. Backspace is not supported by
 *   the interpreter yet (typing a wrong character means retyping the line).
 *   See README.md for the statement list and the known limitations.
 *
 * STRUCTURE (all inside this file except the CPU board and the Mango One
 * video parts)
 *   computer          the gate-level MC14500 board (computer.v + HC*.v + 6116)
 *   rom               32 KB behavioural ROM, $readmemh("mcbasic.hex")
 *   uart_tx_capture   receives the board's software-clocked serial output
 *                     (UART_clk = scratchpad bit 6, UART_tx = bit 7)
 *   char_fifo         small FIFOs decoupling the slow terminal and the keyboard
 *   uart_rx_gen       turns keyboard bytes into 8N1 frames on UART_rx, 36 clks
 *                     per bit, started only while the CPU polls UART_rx
 *   signetics_term    32-column text terminal (Mango One, CC0)
 *   font_cp437_8x8    character generator (Mango One, CC0)
 *   hvsync_generator  video timing (Mango One, CC0)
 *
 * CLOCKING
 *   `clk` is the 8bitworkshop pixel clock and is the board clock too (one
 *   video pixel per board clock; 309 x 262 clocks per frame). The CPU needs
 *   4 clocks per instruction. UART bit time is 36 clocks, as the interpreter
 *   was written (rxdelh/rxdel/rxbit delays).
 *
 * KEYBOARD (8bitworkshop convention)
 *   keycode[7] set = key waiting, keycode[6:0] = ASCII. Asserting `keystrobe`
 *   makes the simulator clear keycode[7]. keystrobe is held until keycode[7]
 *   drops, so one key is queued exactly once.
 *
 * HISTORY
 *   v0.3 -- keyboard warm-up lengthened to 131072 clocks (more than one video
 *           frame of 80958 clocks, so the IDE's once-per-frame keycode refresh
 *           always happens first). The board needed computer.v v1.2 (glitch-free
 *           DIA/DIB load strobes) to run in the IDE's evaluation order.
 *   v0.2 -- everything resets from `reset` instead of `initial` values and the
 *           keyboard is ignored for 65536 clocks after reset (see v0.3): the IDE's
 *           simulator randomises all state and inputs at power-up (found by
 *           running the IDE's own Verilator + WebAssembly simulator headless:
 *           ghost key pushes, a mis-framed TX capture).
 *   v0.1 -- first version: board + ROM + terminal + keyboard shim.
 * ============================================================================
 */

`include "hvsync_generator.v"
`include "font_cp437_8x8.v"
`include "signetics_term.v"
`include "computer.v"
`include "HC00.v"
`include "HC04.v"
`include "HC08.v"
`include "HC32.v"
`include "HC74.v"
`include "HC138.v"
`include "HC163.v"
`include "HC164.v"
`include "HC165.v"
`include "HC175.v"
`include "HC244.v"
`include "HC259.v"
`include "HC4051.v"
`include "HY6116A.v"
`include "MC14500.v"
// computer.v and MC14500.v end with `default_nettype none in effect
`default_nettype wire

/*
 * ----------------------------------------------------------------------------
 * uart_tx_capture
 *   What: receives one 8N1 byte from the board's software-clocked TX: on each
 *         rising edge of UART_clk the line UART_tx is sampled (start bit 0,
 *         8 data bits LSB first, stop bit 1 -- 10 edges per byte, same state
 *         machine as tb.v). When a byte is complete `tog` flips and `data`
 *         holds the byte (stable until the next byte completes).
 *   In:   reset, UART_clk, UART_tx
 *   Out:  data[7:0], tog
 *   Clobbers: none (own state only)
 * ----------------------------------------------------------------------------
 */
module uart_tx_capture(reset, UART_clk, UART_tx, data, tog);
  input reset, UART_clk, UART_tx;
  output reg [7:0] data;
  output reg tog;

  reg active;
  reg [3:0] ctr;
  reg [7:0] sh;

  // reset (high for 100 clocks at start in 8bitworkshop) discards any edges
  // the board produces while its own state is still random
  always @(posedge UART_clk or posedge reset) begin
    if (reset) begin
      active <= 0; ctr <= 0; sh <= 0; data <= 0; tog <= 0;
    end else if (!active) begin  // start-bit edge
      active <= 1;
      ctr <= 0;
      sh <= 0;
    end else begin
      ctr <= ctr + 1;
      sh <= {UART_tx, sh[7:1]};  // data bits arrive LSB first
      if (ctr == 8) begin        // stop-bit edge: byte complete
        active <= 0;
        data <= sh;
        tog <= ~tog;
      end
    end
  end
endmodule

/*
 * ----------------------------------------------------------------------------
 * char_fifo
 *   What: 32-entry byte FIFO. Push is dropped when full (the CPU cannot be
 *         stalled), pop is ignored when empty.
 *   In:   clk, reset, push, din[7:0], pop
 *   Out:  dout[7:0] (head entry, valid while !empty), empty
 *   Clobbers: none (own state only)
 * ----------------------------------------------------------------------------
 */
module char_fifo(clk, reset, push, din, pop, dout, empty);
  input clk, reset, push, pop;
  input [7:0] din;
  output [7:0] dout;
  output empty;

  reg [7:0] mem[0:31];
  reg [4:0] wp, rp;
  reg [5:0] cnt;

  assign empty = (cnt == 0);
  assign dout = mem[rp];

  wire do_push = push && (cnt != 32);
  wire do_pop = pop && (cnt != 0);

  always @(posedge clk) begin
    if (reset) begin
      wp <= 0; rp <= 0; cnt <= 0;
    end else begin
      if (do_push) begin
        mem[wp] <= din;
        wp <= wp + 1;
      end
      if (do_pop) rp <= rp + 1;
      cnt <= cnt + do_push - do_pop;
    end
  end
endmodule

/*
 * ----------------------------------------------------------------------------
 * uart_rx_gen
 *   What: sends queued keyboard bytes to the board as 8N1 frames on UART_rx.
 *         The interpreter polls UART_rx in a tight loop (the ROM byte at the
 *         PC is 0xA1, `ld 10`) and measures bit times in software, so a frame
 *         may only start while the CPU is in that loop; a queued byte waits
 *         for it (type-ahead). Each bit lasts BITCLKS clocks.
 *   In:   clk, reset, send (byte available), din[7:0], polling (PC at `ld 10`)
 *   Out:  UART_rx (idle high), take (pulses when din has been accepted)
 *   Clobbers: none (own state only)
 * ----------------------------------------------------------------------------
 */
module uart_rx_gen(clk, reset, send, din, polling, UART_rx, take);
  parameter BITCLKS = 36;
  input clk, reset, send, polling;
  input [7:0] din;
  output reg UART_rx;
  output reg take;

  reg busy;
  reg [9:0] frame;
  reg [3:0] bitn;
  reg [6:0] cnt;

  always @(posedge clk) begin
    take <= 0;
    if (reset) begin
      UART_rx <= 1;
      busy <= 0;
      bitn <= 0;
      cnt <= 0;
      frame <= 10'h3ff;
    end else if (!busy) begin
      if (send && polling) begin
        frame <= {1'b1, din, 1'b0};      // stop, data, start (sent LSB first)
        take <= 1;
        busy <= 1;
        bitn <= 0;
        cnt <= BITCLKS - 1;
        UART_rx <= 0;                    // start bit
      end
    end else if (cnt != 0) begin
      cnt <= cnt - 1;
    end else if (bitn == 9) begin        // stop bit finished
      busy <= 0;
      UART_rx <= 1;
    end else begin
      bitn <= bitn + 1;
      UART_rx <= frame[bitn + 1];
      cnt <= BITCLKS - 1;
    end
  end
endmodule

/*
 * ----------------------------------------------------------------------------
 * mc14500_top
 *   What: top level (8bitworkshop names: clk, reset, hsync, vsync, rgb,
 *         keycode, keystrobe).
 *   In:   clk, reset (active high), keycode[7:0]
 *   Out:  hsync, vsync, rgb[2:0] ({b,g,r}; green text), keystrobe
 *   Clobbers: none
 * ----------------------------------------------------------------------------
 */
module mc14500_top(clk, reset, hsync, vsync, rgb, keycode, keystrobe);

  input clk, reset;
  input [7:0] keycode;
  output reg keystrobe;
  output hsync, vsync;
  output [2:0] rgb;

  // 1 = convert typed lower case to upper case (the interpreter wants upper
  // case); the Verilator checks set 0 to type the test inputs unchanged
  parameter UPPER = 1;

  // ---- ROM -----------------------------------------------------------------
  reg [7:0] rom [0:32767];
  wire [14:0] rom_addr;
  wire [7:0] rom_val = rom[rom_addr];
  integer i;
  initial begin
    for (i = 0; i < 32768; i = i + 1) rom[i] = 8'h00;
    $readmemh("mcbasic.hex", rom);
  end

  // ---- board ---------------------------------------------------------------
  wire UART_tx, UART_clk, UART_rx;

  computer board(
    .rom_addr(rom_addr),
    .rom_val(rom_val),
    .UART_tx(UART_tx),
    .UART_clk(UART_clk),
    .UART_rx(UART_rx),
    .rst(!reset),
    .clk(clk)
  );

  // ---- board TX -> terminal ------------------------------------------------
  wire [7:0] tx_data;
  wire tx_tog;
  uart_tx_capture txcap(.reset(reset), .UART_clk(UART_clk), .UART_tx(UART_tx),
                        .data(tx_data), .tog(tx_tog));

  reg tx_tog_d;
  always @(posedge clk) tx_tog_d <= tx_tog;
  wire tx_new = (tx_tog != tx_tog_d);

  wire [7:0] tf_dout;
  wire tf_empty;
  reg te;
  reg [7:0] ti;
  wire tready;

  // the terminal takes one character per scan line, when it says tready
  wire tf_pop = tready && !tf_empty && !te;
  char_fifo txfifo(.clk(clk), .reset(reset), .push(tx_new), .din(tx_data),
                   .pop(tf_pop), .dout(tf_dout), .empty(tf_empty));
  always @(posedge clk) begin
    te <= tf_pop && !reset;
    if (tf_pop) ti <= tf_dout & 8'h7f;
  end

  // ---- keyboard -> board RX ------------------------------------------------
  // upper-case conversion, keycode[7] = key waiting
  wire [6:0] kc = keycode[6:0];
  wire [6:0] kc_up = (UPPER != 0 && kc >= 7'd97 && kc <= 7'd122) ? (kc - 7'd32) : kc;
  wire kc_ok = (kc_up != 7'd10);       // ignore LF, Enter sends CR

  // The simulator may leave keycode random (bit 7 set) while reset is high at
  // power-up, and clears it only when the first frame starts. So the keyboard
  // is ignored until `warm` has counted 131072 clocks after reset (more than
  // one 80958-clock video frame).
  reg ks_wait;
  reg [17:0] warm;
  wire warm_done = warm[17];
  wire kpush = warm_done && !reset && keycode[7] && !ks_wait && kc_ok;
  always @(posedge clk) begin
    if (reset) begin
      warm <= 0;
      ks_wait <= 0;
      keystrobe <= 0;
    end else if (!warm_done) begin
      warm <= warm + 1;
    end else if (!ks_wait) begin
      if (keycode[7]) begin            // take the key, ask the simulator to clear it
        ks_wait <= 1;
        keystrobe <= 1;
      end
    end else if (!keycode[7]) begin
      ks_wait <= 0;
      keystrobe <= 0;
    end
  end

  wire [7:0] kf_dout;
  wire kf_empty, rx_take;
  char_fifo rxfifo(.clk(clk), .reset(reset), .push(kpush), .din({1'b0, kc_up}),
                   .pop(rx_take), .dout(kf_dout), .empty(kf_empty));

  uart_rx_gen rxgen(.clk(clk), .reset(reset), .send(!kf_empty), .din(kf_dout),
                    .polling(rom_val == 8'hA1), .UART_rx(UART_rx), .take(rx_take));

  // ---- video ---------------------------------------------------------------
  wire display_on;
  wire [8:0] hpos, vpos;
  hvsync_generator hvsync_gen(
    .clk(clk), .reset(reset),
    .hsync(hsync), .vsync(vsync),
    .display_on(display_on), .hpos(hpos), .vpos(vpos)
  );

  wire dot;
  signetics_term terminal(clk, reset, hpos, vpos, tready, dot, te, ti);

  wire r = 1'b0;
  wire g = display_on && dot;
  wire b = 1'b0;
  assign rgb = {b, g, r};

endmodule
