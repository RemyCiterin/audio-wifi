import StmtFSM::*;
import FFT::*;

import Ethernet::*;

import ClientServer::*;
import FixedPoint::*;
import Complex::*;
import GetPut::*;
import Vector::*;
import Real::*;

import Scrambler::*;
import Constants::*;
import Header::*;
import CORDIC::*;

import Synchronization::*;
//import Equalisation::*;
//import Detection::*;
//import Interleaver::*;
//import Viterbi::*;
//import Mapper::*;

import MicroRV::*;

interface SOC_IFC;
  (* always_ready, always_enabled *)
  method Bit#(8) led;

  (* always_ready, always_enabled, prefix="" *)
  method Action btn((* port="btn" *)Bool in);
endinterface

typedef 64 FFT_SIZE;

(* synthesize *)
module mkSoc(SOC_IFC);
  Reg#(Bool) start <- mkReg(False);

  StreamFFT#(FFT_SIZE) fft <- mkStreamFFT64;

  Vector#(FFT_SIZE, Cmplx) vector = replicate(0);

  for (Integer i = 0; i < valueof(FFT_SIZE); i = i + 1) begin
    Real rPart = cos(2.0 * pi * fromInteger(i) / fromInteger(valueof(FFT_SIZE)));
    Real iPart = sin(2.0 * pi * fromInteger(i) / fromInteger(valueof(FFT_SIZE)));
    vector[i] = cmplx(fromReal(rPart), fromReal(iPart));
  end

  Reg#(Bit#(16)) index <- mkReg(0);

  //let cordic_test <- mkCordicTest;
  mkTestMicroRV;

  //mkAutoFSM(seq
  //  while (!start) noAction;

  //  for (index <= 0; index < 64; index <= index + 1) action
  //    fft.put(vector[index]);
  //  endaction

  //  for (index <= 0; index < 64; index <= index + 1) action
  //    Cmplx x <- fft.get;
  //    //$write(formatFxpt(x.rel), ", ");
  //    fxptWrite(8, x.rel); $write(" "); fxptWrite(8, x.img); $display;
  //    //$write(formatFxpt(x.img));
  //    //$display;
  //  endaction
  //  while (True) action endaction
  //endseq);

  //let test <- mkTestSynchronizer;

  method led = 0;
  method btn = start._write;
endmodule

module mkSocSim(Empty);
  let soc <- mkSoc;
  rule start_rl;
    soc.btn(True);
  endrule
endmodule
