/*
 * Copyright (c) 2024 Tiny Tapeout LTD
 * SPDX-License-Identifier: Apache-2.0
 * Author: Uri Shaked
 * Modified: a smiley that bounces with gravity, sized for a single tile
 */

`default_nettype none

module tt_um_adrianoliveiro_bouncy (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered, so you can ignore it
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);

  localparam [9:0] RIGHT_WALL = 640 - 64;
  localparam signed [12:0] FLOOR = (480 - 64) * 4;  // heights are in quarter pixels

  wire hsync;
  wire vsync;
  wire video_active;
  wire [9:0] pix_x;
  wire [9:0] pix_y;
  reg [1:0] R;
  reg [1:0] G;
  reg [1:0] B;

  // TinyVGA PMOD
  assign uo_out  = {hsync, B[0], G[0], R[0], vsync, B[1], G[1], R[1]};
  assign uio_out = 0;
  assign uio_oe  = 0;
  wire _unused_ok = &{ena, ui_in[7:1], uio_in};

  hvsync_generator vga_sync_gen (
      .clk(clk),
      .reset(~rst_n),
      .hsync(hsync),
      .vsync(vsync),
      .display_on(video_active),
      .hpos(pix_x),
      .vpos(pix_y)
  );

  // ---------------- Position and speed ----------------
  reg [9:0] left;
  reg [10:0] pos_y;        // quarter pixels, 0 is the top
  reg signed [7:0] vel_y;  // positive is down
  reg dir_x;
  reg [7:0] lfsr;          // random numbers

  // ---------------- Picture: 32x32, drawn at 64x64 ----------------
  wire [9:0] ox = pix_x - left;
  wire [9:0] oy = pix_y - {1'b0, pos_y[10:2]};
  wire in_box = ox[9:6] == 0 && oy[9:6] == 0;
  wire [4:0] tx = ox[5:1];
  wire [4:0] row = oy[5:1];
  // The face is symmetrical, so only half of each row is stored
  wire [3:0] col = tx[4] ? ~tx[3:0] : tx[3:0];

  reg [15:0] face_row;
  always @(*) begin
    case (row)
      5'd0 : face_row = 16'b1111000000000000;
      5'd1 : face_row = 16'b1111111000000000;
      5'd2 : face_row = 16'b1111111110000000;
      5'd3 : face_row = 16'b1111111111000000;
      5'd4 : face_row = 16'b1111111111100000;
      5'd5 : face_row = 16'b1111111111110000;
      5'd6 : face_row = 16'b1111111111111000;
      5'd7 : face_row = 16'b1111111111111100;
      5'd8 : face_row = 16'b1110001111111100;
      5'd9 : face_row = 16'b1110001111111110;
      5'd10: face_row = 16'b1110001111111110;
      5'd11: face_row = 16'b1110001111111110;
      5'd12: face_row = 16'b1110001111111111;
      5'd13: face_row = 16'b1110001111111111;
      5'd14: face_row = 16'b1110001111111111;
      5'd15: face_row = 16'b1111111111111111;
      5'd16: face_row = 16'b1111111111111111;
      5'd17: face_row = 16'b1111111111111111;
      5'd18: face_row = 16'b1111111111111111;
      5'd19: face_row = 16'b1111111111111111;
      5'd20: face_row = 16'b1111111001111110;
      5'd21: face_row = 16'b1111110011111110;
      5'd22: face_row = 16'b1111100011111110;
      5'd23: face_row = 16'b1110000111111100;
      5'd24: face_row = 16'b0000011111111100;
      5'd25: face_row = 16'b0001111111111000;
      5'd26: face_row = 16'b1111111111110000;
      5'd27: face_row = 16'b1111111111100000;
      5'd28: face_row = 16'b1111111111000000;
      5'd29: face_row = 16'b1111111110000000;
      5'd30: face_row = 16'b1111111000000000;
      5'd31: face_row = 16'b1111000000000000;
    endcase
  end

  wire face = face_row[col];
  wire splat = 1'b0
                | (row == 5'd6 && tx >= 5'd3 && tx < 5'd8)
                | (row == 5'd7 && tx >= 5'd4 && tx < 5'd9)
                | (row == 5'd8 && tx >= 5'd5 && tx < 5'd10)
                | (row == 5'd9 && tx >= 5'd7 && tx < 5'd11)
                | (row == 5'd10 && tx >= 5'd8 && tx < 5'd12)
                | (row == 5'd11 && tx >= 5'd10 && tx < 5'd12)
                | (row == 5'd4 && tx >= 5'd7 && tx < 5'd8);

  always @(posedge clk) begin
    if (~rst_n) begin
      R <= 0;
      G <= 0;
      B <= 0;
    end else begin
      R <= 0;
      G <= 0;
      B <= 0;
      if (video_active && in_box && face) begin
        R <= 2'b11;
        G <= splat ? 2'b00 : 2'b11;  // yellow face, red splat
      end
    end
  end

  // ---------------- Physics, once per frame ----------------
  wire frame_tick = pix_x == 0 && pix_y == 480;
  wire signed [7:0] vel_next = vel_y + 8'sd1;  // gravity
  wire signed [12:0] y_next = $signed({2'b0, pos_y}) + vel_next;
  // Random bounce strength; hold ui_in[0] for the strongest
  wire signed [7:0] launch = ui_in[0] ? 8'sd55 : $signed({4'b0010, lfsr[3:0]}) + 8'sd8;

  always @(posedge clk) begin
    if (~rst_n) begin
      left <= 200;
      pos_y <= 0;
      vel_y <= 0;
      dir_x <= 1;
      lfsr <= 8'hA5;
    end else if (frame_tick) begin
      lfsr <= {lfsr[6:0], lfsr[7] ^ lfsr[5] ^ lfsr[4] ^ lfsr[3]};

      if (y_next >= FLOOR) begin
        pos_y <= FLOOR[10:0];
        vel_y <= -launch;
      end else if (y_next < 0) begin
        pos_y <= 0;
        vel_y <= 0;
      end else begin
        pos_y <= y_next[10:0];
        vel_y <= vel_next;
      end

      left <= dir_x ? left + 10'd2 : left - 10'd2;
      if (dir_x && left >= RIGHT_WALL - 10'd2) dir_x <= 0;
      if (!dir_x && left <= 10'd2) dir_x <= 1;
    end
  end

endmodule
