import UART::*;
import FIFOF::*;
import Clocks::*;
import StmtFSM::*;
import BRAMCore::*;
import MicroRV::*;
import BRAMFIFO::*;
import DReg::*;

export RmiiFabric(..);
export RmiiUser(..);
export Rmii(..);
export mkRmii;

interface RmiiFabric;
  (* always_ready, always_enabled *)
  method ActionValue#(Bit#(2)) rmii_tx;
  (* always_ready, always_enabled, prefix="rmii" *)
  method Bool rmii_tx_en;

  (* always_ready, always_enabled *)
  method Bool rmii_mdc; // Management clock

  (* always_ready, always_enabled, prefix="rmii" *)
  method Action rmii_rx(Bool crs, Bit#(2) rx);
endinterface

interface RmiiUser;
  method Action send(Bit#(8) data, Bool last);
  method ActionValue#(Tuple2#(Bit#(8), Bool)) receive;
endinterface

interface Rmii;
  (* prefix = "" *)
  interface RmiiFabric fabric;

  interface RmiiUser user;
endinterface

typedef enum {
  // No CRS signal
  Wait,

  // 5-pattern (rx == 2'b01)
  Pattern01,

  // Frame
  Frame
} RxState deriving(Bits, FShow, Eq);

typedef union tagged {
  // Send a packet
  void Ready;

  // Wait some time before accepting the next packet
  Bit#(16) Wait;
} TxState deriving(Bits, FShow, Eq);

typedef 4096 CYCLIC_BUF_SIZE;
typedef TLog#(CYCLIC_BUF_SIZE) CYCLIC_BUF_LOG_SIZE;
Integer cyclic_buf_size = valueof(CYCLIC_BUF_SIZE);
Integer max_inflight_packets = 32;

interface CyclicBuffer;
  (* always_ready *)
  method Action put(Bit#(8) data, Bool last);

  (* always_ready *)
  method ActionValue#(Tuple3#(Bool, Bit#(8), Bool)) get;
endinterface

(* synthesize *)
module mkTestFIFOF(FIFOF#(Bit#(CYCLIC_BUF_LOG_SIZE)));
  let fifo <- mkSizedBRAMFIFOF(max_inflight_packets);
  return fifo;
endmodule

(* synthesize *)
module mkCyclicBuffer(CyclicBuffer);
  // Up to 32 packets in the waiting list, use LSizedFIFOF to avoid conflicts between put/get ports
  FIFOF#(Bit#(CYCLIC_BUF_LOG_SIZE)) size_fifo <- mkLSizedFIFOF(max_inflight_packets);

  BRAM_DUAL_PORT#(Bit#(CYCLIC_BUF_LOG_SIZE), Bit#(8)) buffer <- mkBRAMCore2(cyclic_buf_size, False);
  Reg#(Bit#(CYCLIC_BUF_LOG_SIZE)) head[2] <- mkCReg(2, 0);
  Reg#(Bit#(CYCLIC_BUF_LOG_SIZE)) tail[2] <- mkCReg(2, 0);
  Reg#(Bit#(CYCLIC_BUF_LOG_SIZE)) size[2] <- mkCReg(2, 0);
  Reg#(Bool) full[2] <- mkCReg(2, False);

  // Put side only
  Reg#(Bool) drop <- mkReg(False);
  Reg#(Bool) put_first <- mkReg(True);

  Reg#(Bit#(32)) lost_counter <- mkReg(0);

  Reg#(Bit#(CYCLIC_BUF_LOG_SIZE)) get_length <- mkReg(0);

  function Bit#(CYCLIC_BUF_LOG_SIZE) next(Bit#(CYCLIC_BUF_LOG_SIZE) ptr) =
    ptr == fromInteger(cyclic_buf_size-1) ? 0 : ptr+1;

  Integer put_port = 1;
  Integer get_port = 0;

  // `get` result is computed one cycle before returning the result and the `last` allowing to read
  // into the BRAM (1-cycle of latency). A level-fifo is used to manage sync and save the `last`
  // field of the response
  FIFOF#(Bool) get_fifo <- mkLFIFOF;

  // Only execute if the length of the current packet is not zero
  rule get_rl if (get_length != 0 || (size_fifo.notEmpty && size_fifo.first != 0));
    let length = get_length == 0 ? (size_fifo.notEmpty ? size_fifo.first : 0) : get_length;
    if (get_length == 0 && size_fifo.notEmpty) size_fifo.deq;
    buffer.b.put(False, tail[get_port], ?);
    tail[get_port] <= next(tail[get_port]);
    get_length <= length - 1;
    full[get_port] <= False;

    // Enq `True` is the byte is the last one of the packet
    get_fifo.enq(length == 1);
  endrule

  method Action put(Bit#(8) data, Bool last);
    put_first <= last;

    Bool rdy = !full[put_port] && size_fifo.notFull && !drop &&
      size[put_port] != fromInteger(cyclic_buf_size-2);

    // Stop sending the packet if we previously decided to drop it or if a buffer is full
    if (rdy) begin
      if (last) size_fifo.enq(size[put_port]+1);
      size[put_port] <= last ? 0 : size[put_port]+1;

      full[put_port] <= next(head[put_port]) == tail[put_port];
      head[put_port] <= next(head[put_port]);
      drop <= False;

      buffer.a.put(True, head[put_port], data);
    end else begin
      // Ignore the current packet
      drop <= last ? False : True;

      // Drop the current packet
      head[put_port] <= head[put_port] - size[put_port];
      if (size[put_port] != 0) full[put_port] <= False;
      size[put_port] <= 0;
    end
  endmethod

  method ActionValue#(Tuple3#(Bool, Bit#(8), Bool)) get;
    if (get_fifo.notEmpty) begin
      get_fifo.deq;
      return tuple3(True, buffer.b.read, get_fifo.first);
    end else return tuple3(False, ?, False);
  endmethod
endmodule

(* synthesize *)
module mkRmii(Clock rmii_clk, Rmii ifc);
  Clock clk <- exposeCurrentClock;
  Reset rst <- exposeCurrentReset;
  Reset rmii_rst <- mkAsyncReset(2, rst, rmii_clk);

  Reg#(Bit#(8)) tx_acc <- mkReg(0, clocked_by rmii_clk, reset_by rmii_rst);
  Reg#(Bit#(8)) rx_acc <- mkReg(0, clocked_by rmii_clk, reset_by rmii_rst);
  Reg#(Bit#(4)) tx_mask <- mkReg(0, clocked_by rmii_clk, reset_by rmii_rst);
  Reg#(Bit#(4)) rx_mask <- mkReg(0, clocked_by rmii_clk, reset_by rmii_rst);
  Reg#(Bool) rx_first <- mkReg(True, clocked_by rmii_clk, reset_by rmii_rst);

  Reg#(RxState) rx_state <- mkReg(Wait, clocked_by rmii_clk, reset_by rmii_rst);
  Reg#(TxState) tx_state <- mkReg(Ready, clocked_by rmii_clk, reset_by rmii_rst);

  SyncFIFOIfc#(Tuple2#(Bit#(8), Bool)) tx_fifo <- mkSyncFIFO(32, clk, rst, rmii_clk);
  SyncFIFOIfc#(Tuple2#(Bit#(8), Bool)) rx_fifo <- mkSyncFIFO(32, rmii_clk, rmii_rst, clk);

  CyclicBuffer tx_buf <- mkCyclicBuffer(clocked_by rmii_clk, reset_by rmii_rst);
  CyclicBuffer rx_buf <- mkCyclicBuffer(clocked_by rmii_clk, reset_by rmii_rst);
  Reg#(Maybe#(Bit#(8))) rx_data <- mkDReg(Invalid, clocked_by rmii_clk, reset_by rmii_rst);

  rule to_tx_buf;
    match {.data, .last} = tx_fifo.first;
    tx_buf.put(data, last);
    tx_fifo.deq;
  endrule

  rule from_rx_buf;
    match {.valid, .data, .last} <- rx_buf.get;
    if (valid) rx_fifo.enq(tuple2(data, last));
  endrule

  interface RmiiFabric fabric;
    method Bool rmii_tx_en = unpack(tx_mask[0]);
    method ActionValue#(Bit#(2)) rmii_tx;
      let acc = { 2'b0, tx_acc[7:2] };
      let mask = { 1'b0, tx_mask[3:1] };
      if (mask == 'b0) begin
        case (tx_state) matches
          tagged Wait .counter :
            tx_state <= counter == 0 ? Ready : Wait(counter-1);
          Ready : begin
            match {.valid, .data, .last} <- tx_buf.get;
            if (valid) begin
              if (last) tx_state <= Wait(1024);
              mask = 4'b1111;
              acc = data;
            end
          end
        endcase
      end
      tx_acc <= acc;
      tx_mask <= mask;
      return tx_acc[1:0];
    endmethod

    method rmii_mdc = False;

    method Action rmii_rx(Bool crs, Bit#(2) rx);
      if (rx_data matches tagged Valid .data) begin
        rx_buf.put(data, !crs);
      end

      if (crs) begin
        case (rx_state) matches
          Wait : if (rx == 2'b01) rx_state <= Pattern01;
          Pattern01 :
            if (rx == 2'b11) rx_state <= Frame;
            else if (rx != 2'b01) rx_state <= Wait;
          default : begin
            let acc = { rx, rx_acc[7:2] };
            let mask = { 1'b1, rx_mask[3:1] };
            if (mask == '1) begin
              rx_data <= Valid(acc);
              rx_first <= False;
              rx_mask <= 0;
            end else begin
              rx_mask <= mask;
              rx_acc <= acc;
            end
          end
        endcase
      end else begin
        rx_first <= True;
        rx_state <= Wait;
        rx_mask <= 0;
      end
    endmethod
  endinterface

  interface RmiiUser user;
    method Action send(Bit#(8) data, Bool last) if (tx_fifo.notFull);
      tx_fifo.enq(tuple2(data, last));
    endmethod

    method ActionValue#(Tuple2#(Bit#(8), Bool)) receive if (rx_fifo.notEmpty);
      rx_fifo.deq;
      return rx_fifo.first;
    endmethod
  endinterface
endmodule

interface EthTop;
  (* always_ready, always_enabled *)
  method Bit#(1) ftdi_rxd;
  (* prefix="" *)
  interface RmiiFabric fabric;
  (* always_ready, always_enabled *)
  method Bit#(8) led;
endinterface

Bit#(8) arp_reply[74] = {
  8'h55, 8'h55, 8'h55, 8'h55, 8'h55, 8'h55, 8'h55, 8'hd5,
  8'hff, 8'hff, 8'hff, 8'hff, 8'hff, 8'hff, 8'h00, 8'h40,
  8'h00, 8'h01, 8'h02, 8'h03, 8'h08, 8'h06, 8'h00, 8'h01,
  8'h08, 8'h00, 8'h06, 8'h04, 8'h00, 8'h02, 8'h00, 8'h40,
  8'h00, 8'h01, 8'h02, 8'h03, 8'hc0, 8'ha8, 8'h12, 8'h80,
  8'hff, 8'hff, 8'hff, 8'hff, 8'hff, 8'hff, 8'hc0, 8'ha8,
  8'h12, 8'h80, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00,
  8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00,
  8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h6d, 8'h2a,
  8'hfe, 8'hd9
};

(* synthesize *)
module mkEthTop(Clock rmii_clk, EthTop ifc);
  FIFOF#(Bit#(8)) fifo <- mkSizedFIFOF(128);
  Rmii eth <- mkRmii(rmii_clk);
  let uart <- mkTxUART(217);

  Reg#(Bit#(8)) index <- mkReg(0);
  Reg#(Bit#(32)) counter <- mkReg(0);

  Reg#(Bit#(8)) debug_led <- mkReg(0);

  let cpu <- mkMicroRV(False);
  BRAM_DUAL_PORT_BE#(Bit#(32), Bit#(32), 4) memory <-
    mkBRAMCore2BELoad('h8000 / 4, False, "Mem.hex", False);

  rule imem_req;
    let pc <- cpu.imemReq;
    memory.a.put(0, (pc-'h8000_0000) >> 2, ?);
  endrule

  rule imem_resp;
    cpu.imemResp(memory.a.read);
  endrule

  FIFOF#(Maybe#(Bit#(32))) dmemResp <- mkLFIFOF;

  rule dmem_req;
    cpu.dmem.deq;
    let op = cpu.dmem.request;
    Maybe#(Bit#(32)) resp = Invalid;
    if (op.addr >= 'h8000_0000) memory.b.put(op.mask, (op.addr-'h8000_0000)>>2, op.data);
    if (op.addr == 'h1000_0000 && op.mask[0] == 1) begin
      uart.put(op.data[7:0]);
    end
    if (op.addr == 'h1000_0004 && op.mask[1:0] == 2'b11) begin
      Bool last = unpack(op.data[8]);
      Bit#(8) data = op.data[7:0];

      // Send byte to PHY
      eth.user.send(data, last);
    end
    if (op.addr == 'h1000_0008) begin
      // Read byte from PHI
      match {.data, .last} <- eth.user.receive();
      resp = Valid({0, pack(last), data});
      debug_led <= debug_led + 1;
    end

    dmemResp.enq(resp);
  endrule

  rule dmem_resp;
    dmemResp.deq;
    case (dmemResp.first) matches
      tagged Valid .data : cpu.dmem.respond(data);
      default: cpu.dmem.respond(memory.b.read);
    endcase
  endrule

  //mkAlwaysFSM(seq
  //    for (counter <= 0; counter < 25000000/5; counter <= counter + 1) noAction;
  //    //uart.put(fromInteger(charToInteger("a")));

  //    for (index <= 0; index < 74; index <= index + 1) action
  //      eth.user.send(arp_reply[index], index+1 == 74);
  //    endaction
  //endseq);

  //rule receive;
  //  match {.data, .last} <- eth.user.receive();
  //  debug_led <= debug_led + 1;
  //  fifo.enq(data);
  //endrule
  //
  //rule print;
  //  uart.put(fifo.first);
  //  fifo.deq;
  //endrule

  method fabric = eth.fabric;
  method ftdi_rxd = uart.transmit;
  method led = debug_led;
endmodule

///////////////////////////////////////////////////////////////////////////////////////////////////
// Test the cyclic buffer by sending many packets and checking that the `data` and `last` field of
// the `get` interface of the cyclic buffer correspond to the expected values
///////////////////////////////////////////////////////////////////////////////////////////////////
(* synthesize *)
module mkTestCyclicBuffer(Empty);
  let buffer <- mkCyclicBuffer;

  Integer packet_length = 129;

  Reg#(Bit#(32)) index0 <- mkReg(0);
  Reg#(Bit#(32)) index1 <- mkReg(0);
  Reg#(Bit#(32)) index2 <- mkReg(0);

  Reg#(Bit#(32)) recv_packets <- mkReg(0);
  Reg#(Bit#(32)) send_packets <- mkReg(0);

  // Consumer
  mkAlwaysFSM(seq
    recv_packets <= recv_packets + 1;
    $display("%c%0d %0d ", 13, recv_packets, send_packets);
    for (index1 <= 0; index1 < fromInteger(packet_length); index1 <= index1) seq

      // Make the consumer slower than the producer (the cyclic buffer must drop full packets)
      //for (index2<=0; index2 < 3; index2 <= index2 + 1) noAction;

      action
        match {.valid, .data, .last} <- buffer.get;
        if (valid) begin
          index1 <= index1+1;
          let expected_last = index1 == fromInteger(packet_length-1);

          if (expected_last != last) begin
            $display("ERROR: last %d expected %d", last, expected_last);
            $finish;
          end

          if (data != truncate(index1)) begin
            $display("data: %0d expected: %0d", data, index1);
            $finish;
          end
        end
      endaction
    endseq
  endseq);

  mkAlwaysFSM(seq
    send_packets <= send_packets + 1;
    for (index0 <= 0; index0 < fromInteger(packet_length); index0 <= index0 + 1) seq
      buffer.put(truncate(index0), index0 == fromInteger(packet_length-1));
    endseq
  endseq);
endmodule
