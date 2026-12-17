// Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
/*
 * ============================================================================
 * sim_top.v -- v1.0
 *
 * Verilator-only wrapper around mc14500_top for sim_8bw.cpp. It adds debug
 * outputs through hierarchical references (hpos/vpos/display_on, the captured
 * TX byte, the terminal character memory) so the C++ harness never needs
 * --public-flat-rw: that option changes Verilator's evaluation order and the
 * gated-clock board (PC clock = rst & clk & CLK2_b) then stops running.
 *
 * USAGE: top module of tb_8bw/build.sh; not part of the 8bitworkshop project.
 * HISTORY
 *   v1.0 -- first version.
 * ============================================================================
 */
module sim_top #(parameter UPPER = 1) (
  input clk,
  input reset,
  input [7:0] keycode,
  output keystrobe,
  output hsync,
  output vsync,
  output [2:0] rgb,
  output [8:0] dbg_hpos,
  output [8:0] dbg_vpos,
  output dbg_display_on,
  output dbg_tx_tog,
  output [7:0] dbg_tx_data,
  output [9:0] dbg_scroll,
  input [9:0] dbg_addr,
  output [7:0] dbg_char,
  output [14:0] dbg_rom_addr,
  output dbg_take,
  output dbg_kf_empty,
  output [7:0] dbg_mar,
  output [7:0] dbg_dob,
  output dbg_mar_clk,
  output dbg_dob_clk,
  output dbg_wr_b,
  output dbg_data,
  output [7:0] dbg_dia,
  output [7:0] dbg_dib,
  output dbg_clk2b,
  input [10:0] dbg_ram_addr,
  output [7:0] dbg_ram_data,
  output dbg_uart_rx
);
  mc14500_top #(.UPPER(UPPER)) dut(.clk(clk), .reset(reset), .hsync(hsync), .vsync(vsync),
                  .rgb(rgb), .keycode(keycode), .keystrobe(keystrobe));
  assign dbg_hpos = dut.hpos;
  assign dbg_vpos = dut.vpos;
  assign dbg_display_on = dut.display_on;
  assign dbg_tx_tog = dut.tx_tog;
  assign dbg_tx_data = dut.tx_data;
  assign dbg_scroll = dut.terminal.scroll;
  assign dbg_char = dut.terminal.dshift[dbg_addr];
  assign dbg_rom_addr = dut.rom_addr;
  assign dbg_take = dut.rx_take;
  assign dbg_kf_empty = dut.kf_empty;
  assign dbg_mar = dut.board.MAR;
  assign dbg_dob = dut.board.DOB;
  assign dbg_mar_clk = dut.board.mar_clk;
  assign dbg_dob_clk = dut.board.dob_clk;
  assign dbg_wr_b = dut.board.RAM_WEb;
  assign dbg_data = dut.board.DATA;
  assign dbg_dia = dut.board.U22_dia.state;
  assign dbg_dib = dut.board.U24_dib.state;
  assign dbg_clk2b = dut.board.CLK2_b;
  assign dbg_data = dut.board.DATA;
  assign dbg_dia = dut.board.U22_dia.state;
  assign dbg_dib = dut.board.U24_dib.state;
  assign dbg_clk2b = dut.board.CLK2_b;
  assign dbg_ram_data = dut.board.U21_ram.memory[dbg_ram_addr];
  assign dbg_uart_rx = dut.UART_rx;
endmodule
