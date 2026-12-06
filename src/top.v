module eth_top
(
  input wire CLK,
  input wire RST_N,
  input wire [6:1] btn,
  input wire gp11, gn11, gp12, gn12,
  output wire gn9, gp10, gn10, gp13,
  inout wire gn13,

  output wire ftdi_rxd,
  output wire wifi_en,
  output wire [7:0] led,
);
  assign wifi_en = 0;

  wire[1:0] rmii_tx;
  wire[1:0] rmii_rx;
  assign gp10 = rmii_tx[0];
  assign gn9 = rmii_tx[1];
  assign rmii_rx[0] = gn11;
  assign rmii_rx[1] = gp11;

  mkEthTop eth_top_inst (
    .RST_N(RST_N),
    .CLK(CLK),
    .CLK_rmii_clk(gn12),
    .rmii_tx(rmii_tx),
    .rmii_tx_en(gn10),
    .rmii_rx(rmii_rx),
    .rmii_crs(gp12),
    .rmii_mdc(gp13),
    .ftdi_rxd(ftdi_rxd),
    .led(led),
  );

  //reg [25:0] r = 0;
  //always @(posedge CLK) r <= r + 1;
  //assign led = r[23:16];
endmodule
