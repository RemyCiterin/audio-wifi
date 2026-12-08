import GetPut::*;
import Constants::*;
import ClientServer::*;
import FixedPoint::*;
import Complex::*;
import RegFile::*;
import Vector::*;

import CORDIC::*;
import FFT::*;

import SpecialFIFOs::*;
import BuildVector::*;
import BRAMCore::*;
import StmtFSM::*;
import RegFile::*;
import FIFOF::*;
import Real::*;

Cmplx lts_times[64] = {
  cmplx(0.15625, 0.0), cmplx(-0.0051213, -0.12033),
  cmplx(0.03975, -0.11116), cmplx(0.096832, 0.082798),
  cmplx(0.021112, 0.027886), cmplx(0.059824, -0.087707),
  cmplx(-0.11513, -0.05518), cmplx(-0.038316, -0.10617),
  cmplx(0.097541, -0.025888), cmplx(0.053338, 0.0040763),
  cmplx(0.00098898, -0.115), cmplx(-0.1368, -0.04738),
  cmplx(0.024476, -0.058532), cmplx(0.058669, -0.014939),
  cmplx(-0.022483, 0.16066), cmplx(0.11924, -0.0040956),
  cmplx(0.0625, -0.0625), cmplx(0.036918, 0.098344),
  cmplx(-0.057206, 0.039299), cmplx(-0.13126, 0.065227),
  cmplx(0.082218, 0.092357), cmplx(0.069557, 0.014122),
  cmplx(-0.06031, 0.081286), cmplx(-0.056455, -0.021804),
  cmplx(-0.035041, -0.15089), cmplx(-0.12189, -0.016566),
  cmplx(-0.12732, -0.020501), cmplx(0.075074, -0.07404),
  cmplx(-0.0028059, 0.053774), cmplx(-0.091888, 0.11513),
  cmplx(0.091717, 0.10587), cmplx(0.012285, 0.0976),
  cmplx(-0.15625, 0.0), cmplx(0.012285, -0.0976),
  cmplx(0.091717, -0.10587), cmplx(-0.091888, -0.11513),
  cmplx(-0.0028059, -0.053774), cmplx(0.075074, 0.07404),
  cmplx(-0.12732, 0.020501), cmplx(-0.12189, 0.016566),
  cmplx(-0.035041, 0.15089), cmplx(-0.056455, 0.021804),
  cmplx(-0.06031, -0.081286), cmplx(0.069557, -0.014122),
  cmplx(0.082218, -0.092357), cmplx(-0.13126, -0.065227),
  cmplx(-0.057206, -0.039299), cmplx(0.036918, -0.098344),
  cmplx(0.0625, 0.0625), cmplx(0.11924, 0.0040956),
  cmplx(-0.022483, -0.16066), cmplx(0.058669, 0.014939),
  cmplx(0.024476, 0.058532), cmplx(-0.1368, 0.04738),
  cmplx(0.00098898, 0.115), cmplx(0.053338, -0.0040763),
  cmplx(0.097541, 0.025888), cmplx(-0.038316, 0.10617),
  cmplx(-0.11513, 0.05518), cmplx(0.059824, 0.087707),
  cmplx(0.021112, -0.027886), cmplx(0.096832, -0.082798),
  cmplx(0.03975, 0.11116), cmplx(-0.0051213, 0.12033)
};

interface LtsCorrelator;
  // Add a new sample to the correlator
  method Action push(Tuple2#(Int#(16), Int#(16)) sample);

  // Give the result with a delay of 64 samples
  method Bit#(20) result;
endinterface

///////////////////////////////////////////////////////////////////////////////////////////////////
// Give an estimatied correlation score between the last 64 samples and the Long-Training-Symbol:
// Doing so one can find the instant of the begining of a WIFI frame by finding the time that
// maximize the correlation score.
///////////////////////////////////////////////////////////////////////////////////////////////////
(* synthesize *)
module mkLtsCorrelator(LtsCorrelator);
  Vector#(64, Reg#(Int#(10))) rel_buffer <- replicateM(mkReg(0));
  Vector#(64, Reg#(Int#(10))) img_buffer <- replicateM(mkReg(0));

  method Action push(Tuple2#(Int#(16), Int#(16)) sample);
    Bit#(1) rel = msb(sample.fst);
    Bit#(1) img = msb(sample.snd);

    for (Integer i=0; i < 64; i = i + 1) begin
      Int#(10) acc_rel = i == 0 ? 0 : rel_buffer[i-1];
      Int#(10) acc_img = i == 0 ? 0 : img_buffer[i-1];
      Bit#(1) lts_img = ~msb(lts_times[i].img);
      Bit#(1) lts_rel = msb(lts_times[i].rel);

      Int#(10) rr = (lts_rel ^ rel) == 1 ? -1 : 1;
      Int#(10) ii = (lts_img ^ img) == 1 ? -1 : 1;
      Int#(10) ri = (lts_rel ^ img) == 1 ? -1 : 1;
      Int#(10) ir = (lts_img ^ rel) == 1 ? -1 : 1;

      rel_buffer[i] <= rr - ii + acc_rel;
      img_buffer[i] <= ir + ri + acc_img;
    end
  endmethod

  method result =
    signExtend(pack(rel_buffer[63])) * signExtend(pack(rel_buffer[63])) +
    signExtend(pack(img_buffer[63])) * signExtend(pack(img_buffer[63]));
endmodule

interface StsCorrelator;
  method Action push(Cmplx0 sample);
  (* always_ready *) method Cmplx0 score_y;
  (* always_ready *) method Fxpt0 score_z;
endinterface

typedef Complex#(Int#(32)) Cmplx0;
typedef Int#(32) Fxpt0;
/////////////////////////////////////////////////////////////////////////////////////////////////
// Schmidl & Cox algorithm based coarse synchronization:
//
// The short training symbol is a symbol of 16 samples repeated 10 times, so the algorithm work by
// computing the correlation between `X(t-16*9...t)` and `X(t-16*10...t-16)`. Each times we see
// a peak of this metric we known that we observed such a symbol during the previous 160 samples.
//
// Let `Y(t)` be `X(t) * X(t-16).conjugate()`, I compute this correlation by accumulating the sum
// of the last 144=16*9 values of `Y` using a shift register.
//
// In addition I compute the sum of the norm of the last 144*16*9 samples and compare the previous
// metric: if the ratio of the previous metric by this norm is too low, this means that I'am just
// looking at noise.
/////////////////////////////////////////////////////////////////////////////////////////////////
(* synthesize *)
module mkStsCorrelator(StsCorrelator);
  Reg#(Cmplx0) accumulator_y <- mkReg(0);
  Reg#(Fxpt0) accumulator_z <- mkReg(0);
  ShiftReg#(Cmplx0) buffer_x_16 <- mkShiftReg(16, constFn(0));
  ShiftReg#(Fxpt0) buffer_z_144 <- mkShiftReg(16*9, constFn(0));
  ShiftReg#(Cmplx0) buffer_y_144 <- mkShiftReg(16*9, constFn(0));
  Reg#(Cmplx0) last_sample <- mkReg(0);

  // Compute X(t) and X(t-16)
  Cmplx0 x_t = last_sample;
  Cmplx0 x_tm16 = buffer_x_16.first;

  // Compute Y(t) and Y(t-16*9)
  Cmplx0 y_tm144 = buffer_y_144.first;
  Cmplx0 y_t = x_t * cmplxConj(x_tm16);

  // Compute Z(t) and Z(t-16*9)
  Fxpt0 z_tm144 = buffer_z_144.first;
  Fxpt0 z_t = (x_t * cmplxConj(x_t)).rel;

  method Action push(Cmplx0 sample);
    // Update integral computations
    //$write("z_t => "); fxptWrite(8,z_t); $display(" ");
    //$write("y_t => "); fxptWrite(8,y_t.rel); $write(" "); fxptWrite(8,y_t.img); $display(" ");
    //$write("acc_y => "); fxptWrite(8,accumulator_y.rel); $write(" "); fxptWrite(8,accumulator_y.img); $display(" ");
    //$write("acc_z => "); fxptWrite(8,accumulator_z); $display;
    accumulator_z <= accumulator_z + z_t - z_tm144;
    accumulator_y <= accumulator_y + y_t - y_tm144;

    // Update the shift registers
    buffer_z_144.push(z_t);
    buffer_y_144.push(y_t);
    buffer_x_16.push(x_t);
    last_sample <= sample;
  endmethod

  method Cmplx0 score_y = accumulator_y;
  method Fxpt0 score_z = accumulator_z;
endmodule

interface Synchronizer;
  // Send a new sample to the synchronizer
  method Action put_sample(Tuple2#(Int#(16), Int#(16)) sample);

  // An OFDM symbol extracted from the input samples by the synchronizer
  method ActionValue#(Tuple2#(Int#(16), Int#(16))) get_ofdm_sample;

  // Inform the synchronizer of the end of a frame
  method Action back_to_idle;
endinterface

typedef enum {
  Idle,
  WaitForLts,
  Lts,
  Send
} Synchronizer_State deriving(Bits, Eq, FShow);

///////////////////////////////////////////////////////////////////////////////////////////////////
// Detect the begining of a frame using two correlation alsorithms based on the training sequences,
// this module can accept samples (as long as it's internal buffer are not full). Then when it
// found a wifi frame, it can forward the symbols to the rest of the decoder starting from the
// second long training symbol (such that it can be used for channel estimation) up to a
// `back_to_idle` signal indicating the end of the frame.
///////////////////////////////////////////////////////////////////////////////////////////////////
(* synthesize *)
module mkSynchronizer(Synchronizer);
  LtsCorrelator lts_correlator <- mkLtsCorrelator;
  StsCorrelator sts_correlator <- mkStsCorrelator;

  // use a sized fifo because some computations (like cordic can take time)
  FIFOF#(Tuple2#(Int#(16), Int#(16))) input_samples <- mkSizedFIFOF(128);

  //FIFOF#(Vector#(64, Cmplx)) output_symbols <- mkFIFOF;
  FIFOF#(Tuple2#(Int#(16), Int#(16))) outputs <- mkFIFOF;

  Reg#(Bit#(32)) input_number <- mkReg(0);

  // Keep track of the last 64 samples
  ShiftReg#(Tuple2#(Int#(16), Int#(16))) input_buffer <- mkShiftReg(64, constFn(?));

  Action deq_input_samples = action
    match {.rel, .img} = input_samples.first;
    Cmplx0 sample =
      cmplx(
        rel > 0 ? 1 : -1,
        img > 0 ? 1 : -1
        //Fxpt{i: rel > 0 ? 0 : -1, f: pack(rel)},
        //Fxpt{i: img > 0 ? 0 : -1, f: pack(img)}
      );

    sts_correlator.push(sample);
    lts_correlator.push(input_samples.first);
    input_buffer.push(input_samples.first);
    input_number <= input_number + 1;
    input_samples.deq;
  endaction;

  Reg#(Synchronizer_State) state <- mkReg(Idle);

  /////////////////////////////////////////////////////////////////////////////////////////////////
  // Schmidl & Cox algorithm based coarse synchronization:
  //
  // Use the signals given by the sts correlator to find the end of the short training symbols.
  /////////////////////////////////////////////////////////////////////////////////////////////////
  //Fxpt0 y_z_threshold = 0.5;

  Integer peak_length = 8;
  Reg#(Fxpt0) peak_detector[peak_length*2+1];
  for (Integer i=0; i < peak_length*2+1; i = i + 1) peak_detector[i] <- mkReg(0);

  rule schmidl_cox_rl if (state == Idle);
    deq_input_samples;

    // Compute the norm of sum Y(t) and sum Z(t) for peak detection
    Fxpt0 z_norm = sts_correlator.score_z * sts_correlator.score_z;
    Fxpt0 y_norm = (sts_correlator.score_y * cmplxConj(sts_correlator.score_y)).rel;
    //Fxpt0 z_norm = abs(sts_correlator.score_z);
    //Fxpt0 y_norm = abs(sts_correlator.score_y.rel) + abs(sts_correlator.score_y.img);

    // Compare the power of Y and Z: low power peaks are not considered valids
    if (y_norm*2 > z_norm) begin
      // Peak detection algorithm
      Bool is_peak = True;
      for (Integer i=0; i < peak_length; i = i + 1) begin
        if (peak_detector[i] > peak_detector[peak_length]) is_peak = False;
        if (peak_detector[peak_length+1+i] > peak_detector[peak_length]) is_peak = False;
      end

      if (is_peak) begin
        state <= WaitForLts;
        $display("found peak at %d", input_number);
      end
    end

    peak_detector[2*peak_length] <= y_norm;
    for (Integer i=0; i < 2*peak_length; i = i + 1) begin
      peak_detector[i] <= peak_detector[i+1];
    end

    $display("samples[%0d] = ", input_number, y_norm, z_norm);
    //$write("samples[%0d] = ", input_number);
    //fxptWrite(8, y_norm);
    //$write("  ");
    //fxptWrite(8, z_norm);
    //$display;
  endrule

  /////////////////////////////////////////////////////////////////////////////////////////////////
  // Long training symbol synchronization:
  // Now that we found the approximate time of the end of the short training symbols, we can start
  // to search for the set of samples that maximize the correlation with the expected long training
  // symbol. Doing so we can find a more precise estimation of the begining of a symbol.
  /////////////////////////////////////////////////////////////////////////////////////////////////
  Reg#(Bit#(20)) best_correlation <- mkReg(0);
  Reg#(Bit#(32)) best_correlation_delay <- mkReg(0);
  Reg#(Bit#(32)) lts_delay <- mkReg(0);
  Integer lts_sync_range = 10;

  rule lts_sync if (state == WaitForLts);
    deq_input_samples;

    $display("correlation at time %d is %d", input_number, lts_correlator.result);

    if (lts_correlator.result > best_correlation) begin
      best_correlation <= lts_correlator.result;
      best_correlation_delay <= lts_delay;
    end


    if (lts_delay == fromInteger(16 * 5 - peak_length + lts_sync_range)) begin
      $display("best correlation time: %d", input_number - lts_delay + best_correlation_delay);
      $display("time: %d", input_number);
      lts_delay <= lts_delay + 1 - best_correlation_delay;
      state <= Lts;
    end else begin

      lts_delay <= lts_delay + 1;
    end
  endrule

  rule lts2 if (state == Lts);
    lts_delay <= lts_delay == 80 ? 0 : lts_delay + 1;
    if (lts_delay == 80) state <= Send;
    deq_input_samples;
  endrule

  rule skip_send if (state == Send && lts_delay > 64);
    lts_delay <= lts_delay == 80 ? 0 : lts_delay + 1;
    deq_input_samples;
  endrule

  method put_sample = input_samples.enq;

  method Action back_to_idle if (state == Send && lts_delay == 80);
    best_correlation <= 0;
    outputs.clear();
    lts_delay <= 0;
    state <= Idle;
  endmethod

  method ActionValue#(Tuple2#(Int#(16), Int#(16))) get_ofdm_sample
    if (state == Send && lts_delay < 64);
    lts_delay <= lts_delay == 80 ? 0 : lts_delay + 1;
    deq_input_samples;
    return input_buffer.first;
  endmethod
endmodule

///////////////////////////////////////////////////////////////////////////////////////////////////
// A simple square wave numeric oscilator, it's not necessary to use a more complex one because we
// then use a low-pass-filter to remove the high-frequency harmonics generated by the low precision
// of the oscilator.
///////////////////////////////////////////////////////////////////////////////////////////////////
(* synthesize *)
module mkNumericOscilator#(Bit#(32) frequency, Bit#(32) sample_rate) (Get#(Cmplx));
  Reg#(Bit#(32)) phase <- mkReg(0);

  method ActionValue#(Cmplx) get;
    // Update oscilator phase
    phase <= phase + frequency < sample_rate ? phase + frequency : phase + frequency - sample_rate;

    if (4 * phase < 1 * sample_rate) return cmplx(1,1);
    else if (4 * phase < 2 * sample_rate) return cmplx(-1,1);
    else if (4 * phase < 3 * sample_rate) return cmplx(-1,-1);
    else return cmplx(1,-1);
  endmethod
endmodule

interface CarrierDemodulation;
  method Action setInputSamplingRate(Bit#(32) inputSamplingRate);
  method Action setDownSamplingRate(Bit#(32) downSamplingRate);
  method Action setFrequency(Bit#(32) frequency);

  method Action put(Int#(8) sample);
  method ActionValue#(Tuple2#(Int#(16), Int#(16))) get;
endinterface

(* synthesize *)
module mkCarrierDemodulation(CarrierDemodulation);
  // Filter parameters
  Reg#(Bit#(32)) inputSamplingRate <- mkReg(44100);
  Reg#(Bit#(32)) downSamplingRate <- mkReg(200);
  Reg#(Bit#(32)) frequency <- mkReg(2000);

  // Down sampling counter
  Reg#(Bit#(32)) counter <- mkReg(0);

  // Carrier phase counter
  Reg#(Bit#(32)) phase <- mkReg(0);
  Action updatePhase = action
    phase <=
      phase + frequency < inputSamplingRate ?
        phase + frequency :
        phase + frequency - inputSamplingRate;
  endaction;

  function Tuple2#(t, t) applyPhase(t sample) provisos(Arith#(t));
    if (4 * phase < 1 * inputSamplingRate) return tuple2(sample,sample);
    else if (4 * phase < 2 * inputSamplingRate) return tuple2(-sample,sample);
    else if (4 * phase < 3 * inputSamplingRate) return tuple2(-sample,-sample);
    else return tuple2(sample,-sample);
  endfunction

  FIFOF#(Tuple2#(Int#(16), Int#(16))) outputQ <- mkFIFOF;
  Reg#(Int#(16)) acc_rel <- mkReg(0);
  Reg#(Int#(16)) acc_img <- mkReg(0);

  method Action put(Int#(8) sample);
    match {.rel, .img} = applyPhase(sample);

    if (counter+1 >= downSamplingRate) begin
      outputQ.enq(tuple2(acc_rel, acc_img));
      counter <= 0;
      acc_rel <= 0;
      acc_img <= 0;
    end else begin
      acc_rel <= acc_rel + signExtend(rel);
      acc_img <= acc_img + signExtend(img);
      counter <= counter + 1;
    end

    updatePhase;
  endmethod

  method setInputSamplingRate = inputSamplingRate._write;
  method setDownSamplingRate = downSamplingRate._write;
  method setFrequency = frequency._write;

  method get = toGet(outputQ).get;
endmodule

(* synthesize *)
module mkTest(Synchronizer);
  let ifc <- mkSynchronizer;
  return ifc;
endmodule
