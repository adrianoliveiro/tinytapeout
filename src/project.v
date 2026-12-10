/*
 * Copyright (c) 2024 Tiny Tapeout LTD
 * SPDX-License-Identifier: Apache-2.0
 * Author: Uri Shaked
 * Modified: small spinning logos that bounce, split and collide
 */

`default_nettype none

parameter DISPLAY_WIDTH = 640;  // VGA display width
parameter DISPLAY_HEIGHT = 480;  // VGA display height

`define COLOR_WHITE 3'd7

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

  localparam N = 4;              // most balls on screen
  localparam [9:0] BOX = 43;     // logo size on screen, one third of 128

  // Positions and speeds are in quarter pixels
  localparam signed [12:0] MAX_X = (DISPLAY_WIDTH - 43) * 4;
  localparam signed [12:0] MAX_Y = (DISPLAY_HEIGHT - 43) * 4;
  localparam signed [12:0] SPEED_X = 8;
  localparam signed [12:0] MIN_LAUNCH = 27;  // weakest bounce; adds 0..31 at random
  localparam signed [12:0] TOP_SPEED = 64;
  localparam signed [12:0] SPAWN_GAP = 176;  // 44 pixels
  localparam [7:0] SPLIT_CHANCE = 51;        // out of 256, about 20%

  // Two balls overlap if closer than this (an octagon around the circle)
  localparam signed [11:0] TOUCH = 42;
  localparam signed [11:0] TOUCH_DIAG = 59;

  // VGA signals
  wire hsync;
  wire vsync;
  reg [1:0] R;
  reg [1:0] G;
  reg [1:0] B;
  wire video_active;
  wire [9:0] pix_x;
  wire [9:0] pix_y;

  wire cfg_kick = ui_in[0];
  wire cfg_color = ui_in[1];

  // TinyVGA PMOD
  assign uo_out  = {hsync, B[0], G[0], R[0], vsync, B[1], G[1], R[1]};
  assign uio_out = 0;
  assign uio_oe  = 0;
  wire _unused_ok = &{ena, ui_in[7:2], uio_in};

  hvsync_generator vga_sync_gen (
      .clk(clk),
      .reset(~rst_n),
      .hsync(hsync),
      .vsync(vsync),
      .display_on(video_active),
      .hpos(pix_x),
      .vpos(pix_y)
  );

  // ---------------- Ball state ----------------
  reg signed [12:0] bx[0:N-1];
  reg signed [12:0] by[0:N-1];
  reg signed [12:0] vx[0:N-1];
  reg signed [12:0] vy[0:N-1];
  reg [2:0] count;           // balls in play
  reg [7:0] angle;           // shared by all balls
  reg signed [4:0] spin;
  reg [2:0] color_shift;
  reg [15:0] lfsr;           // random numbers

  // ---------------- Rotation ----------------
  function signed [7:0] sine(input [5:0] a);
    reg [4:0] i;
    reg [7:0] m;
    begin
      i = a[4] ? 5'd16 - {1'b0, a[3:0]} : {1'b0, a[3:0]};
      case (i)
        5'd0: m = 0;    5'd1: m = 6;    5'd2: m = 12;   5'd3: m = 19;
        5'd4: m = 24;   5'd5: m = 30;   5'd6: m = 36;   5'd7: m = 41;
        5'd8: m = 45;   5'd9: m = 49;   5'd10: m = 53;  5'd11: m = 56;
        5'd12: m = 59;  5'd13: m = 61;  5'd14: m = 63;  default: m = 64;
      endcase
      sine = a[5] ? -$signed(m) : $signed(m);
    end
  endfunction

  wire signed [7:0] s = sine(angle[7:2]);
  wire signed [7:0] c = sine(angle[7:2] + 6'd16);
  wire signed [14:0] s_ext = s;
  wire signed [14:0] c_ext = c;
  // One screen pixel is three image pixels
  wire signed [14:0] s3 = s_ext + (s_ext <<< 1);
  wire signed [14:0] c3 = c_ext + (c_ext <<< 1);
  wire signed [14:0] corner_u = (15'sd64 - c_ext - s_ext) <<< 6;
  wire signed [14:0] corner_v = (15'sd64 + s_ext - c_ext) <<< 6;

  // ---------------- Drawing: one set of accumulators per ball ----------------
  wire [N-1:0] hit;
  wire [6:0] tex_u[0:N-1];
  wire [6:0] tex_v[0:N-1];

  genvar g;
  generate
    for (g = 0; g < N; g = g + 1) begin : ball
      wire [9:0] x = pix_x - bx[g][11:2];
      wire [9:0] y = pix_y - by[g][11:2];

      reg signed [14:0] row_u, row_v, acc_u, acc_v;
      wire signed [14:0] line_u = (y == 0) ? corner_u : row_u;
      wire signed [14:0] line_v = (y == 0) ? corner_v : row_v;
      wire signed [14:0] u = (x == 0) ? line_u : acc_u;
      wire signed [14:0] v = (x == 0) ? line_v : acc_v;

      always @(posedge clk) begin
        acc_u <= u + c3;
        acc_v <= v - s3;
        if (x == 0) begin
          row_u <= line_u + s3;
          row_v <= line_v + c3;
        end
      end

      // Distance from the ball's centre, for a round outline
      wire [9:0] ax = x > 10'd21 ? x - 10'd21 : 10'd21 - x;
      wire [9:0] ay = y > 10'd21 ? y - 10'd21 : 10'd21 - y;
      wire round = x < BOX && y < BOX && ax <= 10'd20 && ay <= 10'd20 && ax + ay <= 10'd29;

      assign hit[g] = g < count && round && u[14:13] == 0 && v[14:13] == 0;
      assign tex_u[g] = u[12:6];
      assign tex_v[g] = v[12:6];
    end
  endgenerate

  // Balls never overlap, so at most one is under the current pixel
  reg [1:0] which;
  integer k;
  always @(*) begin
    which = 0;
    for (k = 0; k < N; k = k + 1)
      if (hit[k]) which = k[1:0];
  end

  wire pixel_value;
  wire [5:0] color;

  bitmap_rom rom1 (
      .x(tex_u[which]),
      .y(tex_v[which]),
      .pixel(pixel_value)
  );

  palette palette_inst (
      .color_index(cfg_color ? color_shift + {1'b0, which} : `COLOR_WHITE),
      .rrggbb(color)
  );

  always @(posedge clk) begin
    if (~rst_n) begin
      R <= 0;
      G <= 0;
      B <= 0;
    end else begin
      R <= 0;
      G <= 0;
      B <= 0;
      if (video_active && hit != 0 && pixel_value) begin
        R <= color[5:4];
        G <= color[3:2];
        B <= color[1:0];
      end
    end
  end

  // ---------------- Physics, one step per clock during vertical blanking ----------------
  localparam [1:0] IDLE = 0, MOVE = 1, SEPARATE = 2;
  reg [1:0] state;
  reg [1:0] idx;      // ball being moved, or first of the pair
  reg [1:0] other;    // second of the pair
  reg [2:0] movers;   // balls that existed when this frame started
  reg [3:0] pass;
  reg [3:0] shuffle;  // lets the random bits refresh between balls

  wire frame_tick = pix_x == 0 && pix_y == DISPLAY_HEIGHT;

  // Moving ball idx
  wire signed [12:0] vy_fall = vy[idx] >= TOP_SPEED ? TOP_SPEED : vy[idx] + 13'sd1;
  wire signed [12:0] y_next = by[idx] + vy_fall;
  wire signed [12:0] x_next = bx[idx] + vx[idx];
  wire hit_floor = y_next >= MAX_Y;
  wire hit_ceiling = y_next < 0;
  wire hit_right = x_next >= MAX_X;
  wire hit_left = x_next <= 0;
  // Every floor bounce gets its own random energy
  wire signed [12:0] energy = MIN_LAUNCH + $signed({8'b0, cfg_kick ? 5'd31 : lfsr[12:8]});
  wire signed [12:0] child_energy = MIN_LAUNCH + $signed({8'b0, lfsr[15:13], lfsr[1:0]});
  wire signed [12:0] new_vy = hit_floor ? -energy
                            : hit_ceiling ? 13'sd0 : vy_fall;
  wire signed [12:0] new_y = hit_floor ? MAX_Y : hit_ceiling ? 13'sd0 : y_next;
  wire signed [12:0] side_speed = 13'sd4 + $signed({10'b0, lfsr[10:8]});  // 1 to 2.75 pixels
  wire signed [12:0] new_vx = hit_right ? -side_speed : hit_left ? side_speed : vx[idx];
  wire signed [12:0] new_x = hit_right ? MAX_X : hit_left ? 13'sd0 : x_next;
  wire bounced = hit_floor || hit_left || hit_right;
  wire split = bounced && count < N && lfsr[7:0] < SPLIT_CHANCE;
  wire spawn_right = new_x < MAX_X / 2;

  // Checking the pair (idx, other)
  wire signed [11:0] dx = $signed({1'b0, bx[other][12:2]}) - $signed({1'b0, bx[idx][12:2]});
  wire signed [11:0] dy = $signed({1'b0, by[other][12:2]}) - $signed({1'b0, by[idx][12:2]});
  wire signed [11:0] adx = dx < 0 ? -dx : dx;
  wire signed [11:0] ady = dy < 0 ? -dy : dy;
  wire touching = {1'b0, other} < count && adx < TOUCH && ady < TOUCH && adx + ady < TOUCH_DIAG;
  wire along_x = adx >= ady;
  wire approach_x = dx >= 0 ? vx[other] < vx[idx] : vx[other] > vx[idx];
  wire approach_y = dy >= 0 ? vy[other] < vy[idx] : vy[other] > vy[idx];

  // Move one pixel and stay on screen
  function signed [12:0] nudge(input signed [12:0] p, input up, input signed [12:0] limit);
    reg signed [12:0] n;
    begin
      n = up ? p + 13'sd4 : p - 13'sd4;
      nudge = n < 0 ? 13'sd0 : n > limit ? limit : n;
    end
  endfunction

  integer i;
  always @(posedge clk) begin
    if (~rst_n) begin
      for (i = 0; i < N; i = i + 1) begin
        bx[i] <= 800;
        by[i] <= 0;
        vx[i] <= SPEED_X;
        vy[i] <= 0;
      end
      count <= 1;
      angle <= 0;
      spin <= 2;
      color_shift <= 0;
      lfsr <= 16'hACE1;
      state <= IDLE;
      idx <= 0;
      other <= 1;
      movers <= 1;
      pass <= 0;
      shuffle <= 0;
    end else begin
      lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};

      case (state)
        MOVE: begin
          shuffle <= shuffle + 1;
          if (shuffle == 4'd15) begin
            bx[idx] <= new_x;
            by[idx] <= new_y;
            vx[idx] <= new_vx;
            vy[idx] <= new_vy;
            if (bounced) begin
              spin <= new_vx > 0 ? 5'sd5 : -5'sd5;
              color_shift <= color_shift + 1;
            end
            if (split) begin
              // The two halves head away from each other
              bx[count[1:0]] <= spawn_right ? new_x + SPAWN_GAP : new_x - SPAWN_GAP;
              by[count[1:0]] <= new_y;
              vx[count[1:0]] <= spawn_right ? SPEED_X : -SPEED_X;
              vy[count[1:0]] <= hit_floor ? -child_energy : new_vy;
              vx[idx] <= spawn_right ? -SPEED_X : SPEED_X;
              count <= count + 1;
            end
            if ({1'b0, idx} + 3'd1 == movers) begin
              state <= SEPARATE;
              idx <= 0;
              other <= 1;
              pass <= 0;
            end else begin
              idx <= idx + 1;
            end
          end
        end

        SEPARATE: begin
          if (touching) begin
            if (along_x) begin
              bx[idx] <= nudge(bx[idx], dx < 0, MAX_X);
              bx[other] <= nudge(bx[other], dx >= 0, MAX_X);
              if (approach_x) begin
                vx[idx] <= vx[other];
                vx[other] <= vx[idx];
              end
            end else begin
              by[idx] <= nudge(by[idx], dy < 0, MAX_Y);
              by[other] <= nudge(by[other], dy >= 0, MAX_Y);
              if (approach_y) begin
                vy[idx] <= vy[other];
                vy[other] <= vy[idx];
              end
            end
          end
          // Visit every pair, then repeat to settle chains of balls
          if (other != 2'd3) begin
            other <= other + 1;
          end else if (idx != 2'd2) begin
            idx <= idx + 1;
            other <= idx + 2'd2;
          end else begin
            idx <= 0;
            other <= 1;
            pass <= pass + 1;
            if (pass == 4'd15) state <= IDLE;
          end
        end

        default: begin
          if (frame_tick) begin
            state <= MOVE;
            idx <= 0;
            movers <= count;
            angle <= angle + {{3{spin[4]}}, spin};
          end
        end
      endcase
    end
  end

endmodule
