///////////////////////////////////////////////////////////////////////////////////////////////////
/// MicroRV is an easy to embed RISC-V controller implementing RV-32 with optional M-extension.
/// The core is very simple (no interrupt/exception/system instructions support), unknown
/// instructions are simply interpreted as NO-OP.
///
/// On EPC5, this core consume 2000-3000 LUT depending if the M-extension is activated.
///////////////////////////////////////////////////////////////////////////////////////////////////

import FIFOF::*;

import BRAMCore::*;
import RegFile::*;

import Viterbi::*;
import Synchronization::*;
import FixedPoint::*;
import Constants::*;
import Complex::*;

export MicroRV(..);
export DMemRequest(..);
export mkTestMicroRV;
export mkMicroRV;
export DMemPort(..);

typedef Bit#(5) ArchReg;
ArchReg archZero = 0;

typedef enum {
  Err,
  Lui,
  Auipc,
  Add,
  Slt,
  Sltu,
  And,
  Or,
  Xor,
  Sll,
  Sra,
  Srl,
  Sub,
  Jal,
  Jalr,
  Beq,
  Bne,
  Blt,
  Bltu,
  Bge,
  Bgeu,
  Load,
  Store,
  Fence,
  FenceI,
  Csrrw,
  Csrrs,
  Csrrc,
  Wfi,

  // M
  Div,
  Divu,
  Rem,
  Remu,
  Mul,
  Mulh,
  Mulhu,
  Mulhsu
} Opcode deriving(Bits, FShow, Eq);

typedef struct {
  Bit#(32) raw;
  Opcode opcode;
  ArchReg rd;
  ArchReg rs1;
  ArchReg rs2;
  Bit#(32) imm;
  Bool immValid;
  Bit#(2) accessWidth;
  Bool isUnsigned;
  Bool isMemAccess;
  Bit#(12) csr;
  Bool csrI;
  Bool isSystem;
  Bool isBranch;
} RvInstr deriving(Bits, FShow);

function RvInstr decodeRvInstr(Bit#(32) data);
  ArchReg rs1 = data[19:15];
  ArchReg rs2 = data[24:20];
  Bool isMemAccess = False;
  ArchReg rd = data[11:7];
  Opcode operation = Err;
  Bit#(32) imm = ?;

  Bit#(3) funct3 = data[14:12];
  Bit#(7) funct7 = data[31:25];

  Bit#(7) opcode = data[6:0];

  let itype = case (opcode) matches
    7'b0001111 : True;
    7'b0000011 : True;
    7'b0010011 : True;
    7'b1100111 : True;
    7'b1110011 : True;
    .* : False;
  endcase;

  let utype = case (opcode) matches
    7'b0010111 : True;
    7'b0110111 : True;
    .* : False;
  endcase;

  let rtype = opcode == 7'b0110011 || opcode == 7'b0101111 || opcode == 7'b0001011;
  let stype = opcode == 7'b0100011;
  let jtype = opcode == 7'b1101111;
  let btype = opcode == 7'b1100011;

  if (itype) begin
    imm = signExtend(data[31:20]);

    operation = case (tuple4(opcode, funct7, funct3, rs2)) matches
      {7'b1110011, 7'b0001000, 3'b000, 5'b00101} : Wfi;
      {7'b1110011, .*, 3'b101, .*} : Csrrw;
      {7'b1110011, .*, 3'b001, .*} : Csrrw;
      {7'b1110011, .*, 3'b110, .*} : Csrrs;
      {7'b1110011, .*, 3'b010, .*} : Csrrs;
      {7'b1110011, .*, 3'b111, .*} : Csrrc;
      {7'b1110011, .*, 3'b011, .*} : Csrrc;
      {7'b0010011, .*, 3'b000, .*} : Add;
      {7'b0010011, .*, 3'b010, .*} : Slt;
      {7'b0010011, .*, 3'b011, .*} : Sltu;
      {7'b0010011, .*, 3'b111, .*} : And;
      {7'b0010011, .*, 3'b110, .*} : Or;
      {7'b0010011, .*, 3'b100, .*} : Xor;
      {7'b1100111, .*, 3'b000, .*} : Jalr;
      {7'b0010011, 7'b0000000, 3'b001, .*} : Sll;
      {7'b0010011, 7'b0000000, 3'b101, .*} : Srl;
      {7'b0010011, 7'b0100000, 3'b101, .*} : Sra;
      {7'b0000011, .*, .*} :
        funct3[1:0] == 'b11 || funct3 == 3'b110 ? Err : Load;
      {7'b0001111, .*, 3'b000, .*} : rd == 0 ? Fence : Err;
      {7'b0001111, 7'b0000000, 3'b001, 5'b00000} : FenceI;
      .* : Err;
    endcase;

    if (operation == Load || operation == Fence) isMemAccess = True;

    rs2 = 0;
    let nullRd = operation == Wfi || operation == FenceI;
    if (nullRd) rd = archZero;
  end

  if (stype) begin
    rd = archZero;
    isMemAccess = True;
    imm = signExtend({data[31:25], data[11:7]});
    operation = funct3[2] == 1 || funct3[1:0] == 'b11 ? Err : Store;
  end

  if (btype) begin
    rd = archZero;
    imm = signExtend({data[31], data[7], data[30:25], data[11:8], 1'b0});
    operation = case (funct3) matches
      3'b000 : Beq;
      3'b001 : Bne;
      3'b100 : Blt;
      3'b110 : Bltu;
      3'b101 : Bge;
      3'b111 : Bgeu;
      .* : Err;
    endcase;
  end

  if (utype) begin
    imm = signExtend({data[31:12], 12'b0});
    operation = opcode == 7'b0010111 ? Auipc : Lui;
    rs1 = archZero;
    rs2 = archZero;
  end

  if (jtype) begin
    imm = signExtend({data[31], data[19:12], data[20], data[30:21], 1'b0});
    operation = Jal;
  end

  if (rtype) begin
    operation = case (tuple3(opcode, funct7, funct3)) matches
      {7'b0110011, 7'b0000001, 3'b000} : Mul;
      {7'b0110011, 7'b0000001, 3'b001} : Mulh;
      {7'b0110011, 7'b0000001, 3'b010} : Mulhsu;
      {7'b0110011, 7'b0000001, 3'b011} : Mulhu;
      {7'b0110011, 7'b0000001, 3'b100} : Div;
      {7'b0110011, 7'b0000001, 3'b101} : Divu;
      {7'b0110011, 7'b0000001, 3'b110} : Rem;
      {7'b0110011, 7'b0000001, 3'b111} : Remu;
      {7'b0110011, 7'b0000000, 3'b000} : Add;
      {7'b0110011, 7'b0000000, 3'b010} : Slt;
      {7'b0110011, 7'b0000000, 3'b011} : Sltu;
      {7'b0110011, 7'b0000000, 3'b111} : And;
      {7'b0110011, 7'b0000000, 3'b110} : Or;
      {7'b0110011, 7'b0000000, 3'b100} : Xor;
      {7'b0110011, 7'b0100000, 3'b000} : Sub;
      {7'b0110011, 7'b0000000, 3'b001} : Sll;
      {7'b0110011, 7'b0000000, 3'b101} : Srl;
      {7'b0110011, 7'b0100000, 3'b101} : Sra;
      .* : Err;
    endcase;
  end

  return RvInstr{
    rd: rd,
    rs1: rs1,
    rs2: rs2,
    imm: imm,
    raw: data,
    csr: imm[11:0],
    opcode: operation,
    csrI: funct3[2] == 1,
    isMemAccess: isMemAccess,
    accessWidth: funct3[1:0],
    isUnsigned: funct3[2] == 1,
    immValid: utype || stype || itype || jtype || btype,
    isSystem:
      operation == Csrrc || operation == Csrrs || operation == Csrrw ||
      operation == FenceI || operation == Wfi,
    isBranch:
      operation == Bge || operation == Blt || operation == Bgeu ||
      operation == Beq || operation == Bne || operation == Bltu ||
      operation == Jalr || operation == Jal
  };
endfunction

typedef enum {
  SupervisorSoftwareInterrupt = 1,
  MachineSoftwareInterrupt = 3,
  SupervisorTimerInterrupt = 5,
  MachineTimerInterrupt = 7,
  SupervisorExternalInterrupt = 9,
  MachineExternalInterrupt = 11
} CauseInterrupt deriving(Bits);

typedef enum {
  InstructionAddressMisaligned = 0,
  InstructionAccessFault = 1,
  IllegalInstruction = 2,
  Breakpoint = 3,
  LoadAddressMisaligned = 4,
  LoadAccessFault = 5,
  StoreAmoAddressMisaligned = 6,
  StoreAmoAccessFault = 7,
  EcallU = 8,
  EcallS = 9,
  EcallM = 11,
  InstructionPageFault = 12,
  LoadPageFault = 13,
  StoreAmoPageFault = 15
} CauseException deriving(Bits);

typedef struct {
  Bit#(32) pc;
  Bit#(32) rd;
  Bool exception;
  CauseException cause;
  Bit#(32) tval;
} AluResponse deriving(Bits);

typedef struct {
  Bit#(32) pc;
  Bit#(32) rs1;
  Bit#(32) rs2;
  RvInstr instr;
} AluRequest deriving(Bits);

function AluResponse execAlu(AluRequest req, Bool mul);
  let opcode = req.instr.opcode;
  let imm = req.instr.imm;
  let rs1 = req.rs1;
  let rs2 = req.rs2;
  let rs2orImm =
    req.instr.immValid ? req.instr.imm : req.rs2;
  Int#(32) srs1 = unpack(rs1);
  Int#(32) srs2 = unpack(rs2);
  Int#(32) srs2orImm = unpack(rs2orImm);
  let pc = req.pc;

  Bit#(64) mul_lhs = req.instr.opcode == Mulhu ? zeroExtend(rs1) : signExtend(rs1);
  Bit#(64) mul_rhs = req.instr.opcode == Mulh ? signExtend(rs2) : zeroExtend(rs2);

  let rd_mul = case (req.instr.opcode) matches
    Mulh   : (mul_lhs * mul_rhs)[63:32];
    Mulhsu : (mul_lhs * mul_rhs)[63:32];
    Mulhu  : (mul_lhs * mul_rhs)[63:32];
    Mul    : (mul_lhs * mul_rhs)[31:0];
    default: ?;
  endcase;

  let rd = case (req.instr.opcode) matches
    Lui    : imm;
    Auipc  : pc + imm;
    Jalr   : req.pc + 4;
    Jal    : req.pc + 4;
    Add    : rs1 + rs2orImm;
    Sub    : rs1 - rs2orImm;
    And    : rs1 & rs2orImm;
    Or     : rs1 | rs2orImm;
    Xor    : rs1 ^ rs2orImm;
    Sltu   : rs1 < rs2orImm ? 1 : 0;
    Slt    : srs1 < srs2orImm ? 1 : 0;
    Sll    : rs1 << rs2orImm[4:0];
    Srl    : rs1 >> rs2orImm[4:0];
    Sra    : signedShiftRight(rs1, rs2orImm[4:0]);
    default: mul ? rd_mul : 0;
  endcase;

  let nextPc = case (req.instr.opcode) matches
    Bge  : srs1 >= srs2 ? pc + imm : pc + 4;
    Blt  : srs1 < srs2 ? pc + imm : pc + 4;
    Bgeu : rs1 >= rs2 ? pc + imm : pc + 4;
    Beq  : rs1 == rs2 ? pc + imm : pc + 4;
    Bne  : rs1 != rs2 ? pc + imm : pc + 4;
    Bltu : rs1 < rs2 ? pc + imm : pc + 4;
    Jalr : ((rs1 + imm) & ~1);
    Jal  : pc + imm;
    .*   : pc + 4;
  endcase;

  return AluResponse{
    cause: InstructionAddressMisaligned,
    exception: nextPc[1:0] != 0,
    tval: nextPc,
    pc: nextPc,
    rd: rd
  };
endfunction

typedef struct {
  Bit#(32) x1;
  Bit#(32) x2;
  Bool isSigned;
  Bool rem;
} DivRequest deriving(Bits, FShow, Eq);

// Represent an intermediate state
// of the division
typedef struct {
  Bit#(size) index;
  Bit#(size) rem;
  Bit#(size) div;
} DivideUState#(numeric type size) deriving(Bits, FShow, Eq);

function DivideUState#(size) divideInit;
  return DivideUState{
    index: 1 << (valueOf(size) - 1),
    rem: 0,
    div: 0
  };
endfunction

// Let a = b * (2^-(n+1) * q) + 1
//   2 * a = b * (2^-n * q) + 2*r
//   2 * a + 1 = b * (2^-n * q) + 2*r+1
//
// Then we remove b to the reminder if 2*r+1 or 2*r is greater than b
function DivideUState#(size) divideStep(Bit#(size) num, Bit#(size) den, DivideUState#(size) state);
  state.rem = (num & state.index) != 0 ? (state.rem << 1) | 1 : state.rem << 1;

  if (state.rem >= den) begin
    state.rem = state.rem - den;
    state.div = state.div | state.index;
  end

  state.index = state.index >> 1;

  return state;
endfunction

typedef 34 DivideSize;

interface DivServer;
  (* always_ready *) method Action enter(DivRequest req);
  (* always_ready *) method Bit#(32) response;
  (* always_ready *) method Bool valid;
endinterface

module mkDivServer(DivServer);
  Reg#(DivideUState#(DivideSize)) state <- mkRegU;
  Reg#(Bool) used <- mkReg(False);
  Reg#(Bool) isOverflow <- mkRegU;
  Reg#(DivRequest) req <- mkRegU;
  Reg#(Bool) isZero <- mkRegU;

  // Let return Q, R such that
  // N = Q * D + R with sign(R) = sign(N) and 0 <= |R| < |D|

  // First if D < 0 and N > 0
  //   N = -Q * -D + R
  //   with -D > 0, R > 0 and N > 0
  // So we compute q, r = divMod(N, -D) and return (-q, r)

  // Second if D > 0 and N < 0
  //   -N = -Q * D - R
  //   with -N > 0, -R > 0 and D > 0
  // So we compute q, r = divMod(-N, D) and return (-q, -r)

  // Then if D < 0 and N < 0
  //   -N = Q * -D - R
  //   with -N > 0, -D > 0 and N < 0
  // So we compute q, r = divMod(-N, -D) and return (q, -r)

  rule step if (state.index != 0);
    Bit#(DivideSize) n = (req.isSigned ? signExtend(req.x1) : zeroExtend(req.x1));
    Bit#(DivideSize) d = (req.isSigned ? signExtend(req.x2) : zeroExtend(req.x2));
    Int#(DivideSize) n_int = unpack(n);
    Int#(DivideSize) d_int = unpack(d);

    n = req.isSigned && n_int < 0 ? -n : n;
    d = req.isSigned && d_int < 0 ? -d : d;

    state <= divideStep(n, d, state);
  endrule

  method Action enter(DivRequest r);
    isOverflow <= r.x1 == -(1 << 31) && r.x2 == -1 && r.isSigned;
    state <= divideInit;
    isZero <= r.x2 == 0;
    used <= True;
    req <= r;
  endmethod

  method Bit#(32) response;
    Bit#(DivideSize) n = (req.isSigned ? signExtend(req.x1) : zeroExtend(req.x1));
    Bit#(DivideSize) d = (req.isSigned ? signExtend(req.x2) : zeroExtend(req.x2));
    Int#(DivideSize) n_int = unpack(n);
    Int#(DivideSize) d_int = unpack(d);

    if (isZero) return req.rem ? 0 : -1;
    else if (isOverflow) return req.rem ? 0 : req.x1;
    else begin
      if (req.rem) begin
        if (req.isSigned && n_int < 0)
          return -truncate(state.rem);
        else
          return truncate(state.rem);
      end else begin
        if (req.isSigned && ((n_int < 0) != (d_int < 0)))
          return -truncate(state.div);
        else
          return truncate(state.div);
      end
    end
  endmethod

  method Bool valid = used && (isZero || isOverflow || state.index == 0);
endmodule

typedef struct {
  Opcode opcode;
  Bit#(32) val;
  Bit#(32) address;
  Bit#(2) width;
  Bool isUnsigned;
} LsuRequest deriving(Bits);

function LsuRequest getLsuRequest(AluRequest req);
  return LsuRequest{
    opcode: req.instr.opcode,
    address: req.rs1 + req.instr.imm,
    isUnsigned: req.instr.isUnsigned,
    width: req.instr.accessWidth,
    val: req.rs2
  };
endfunction

// Return if a memory operation is aligned
function Bool lsuRequestAligned(LsuRequest req);
  return case (req.width) matches
    2'b10 : req.address[1:0] == 0;
    2'b01 : req.address[0:0] == 0;
    2'b00 : True;
  endcase;
endfunction

function Bit#(4) lsuRequestMask(LsuRequest req);
  return case (req.width) matches
    2'b00 : 4'b0001;
    2'b01 : 4'b0011;
    2'b10 : 4'b1111;
  endcase << req.address[1:0];
endfunction

function Bit#(32) lsuRequestData(LsuRequest req);
  return req.val << {req.address[1:0], 3'b000};
endfunction

function Bit#(32) lsuRequestRd(LsuRequest req, Bit#(32) resp);
  let data = resp >> {req.address[1:0], 3'b000};
  return case (req.width) matches
    2'b00 : req.isUnsigned ? zeroExtend(data[7:0]) : signExtend(data[7:0]);
    2'b01 : req.isUnsigned ? zeroExtend(data[15:0]) : signExtend(data[15:0]);
    2'b10 : data;
  endcase;
endfunction

typedef struct {
  Bit#(32) addr;
  Bit#(32) data;
  Bit#(4) mask;
} DMemRequest deriving(Bits);

interface DMemPort;
  (* always_ready *) method Bool valid;
  (* always_ready *) method DMemRequest request;
  method Action deq;

  method Action respond(Bit#(32) resp);
endinterface

interface MicroRV;
  method ActionValue#(Bit#(32)) imemReq;
  method Action imemResp(Bit#(32) resp);

  interface DMemPort dmem;

  method Bit#(32) instret;
endinterface

typedef struct {
  Bit#(32) pc;
} FetchToDecode deriving(Bits);

typedef struct {
  Bit#(32) pc;
  RvInstr instr;
} DecodeToRR deriving(Bits);

typedef AluRequest RRToExec;

typedef struct {
  AluRequest req;
  AluResponse resp;
} ExecToWB deriving(Bits);

(* synthesize *)
module mkMicroRV#(Bool m_ext) (MicroRV);
  RegFile#(ArchReg, Bit#(32)) rf <- mkRegFileWCF(0,31);
  Reg#(Bit#(32)) pc[2] <- mkCReg(2, 'h8000_0000);
  Reg#(Bool) canFetch[2] <- mkCReg(2, True);

  Reg#(Bit#(32)) cycle <- mkReg(0);
  Reg#(Bit#(32)) instret_r <- mkReg(0);
  rule cycle_step; cycle <= cycle + 1; endrule

  FIFOF#(FetchToDecode) fetch2decode <- mkLFIFOF;
  FIFOF#(DecodeToRR) decode2rr <- mkLFIFOF;
  FIFOF#(RRToExec) rr2exec <- mkLFIFOF;
  FIFOF#(ExecToWB) exec2wb <- mkLFIFOF;

  Wire#(Bool) stall <- mkWire;

  rule hazard;
    Bool rdy = True;
    let rs1 = decode2rr.first.instr.rs1;
    let rs2 = decode2rr.first.instr.rs2;
    if (rr2exec.notEmpty && rs1 != 0 && rs1 == rr2exec.first.instr.rd) rdy = False;
    if (rr2exec.notEmpty && rs2 != 0 && rs2 == rr2exec.first.instr.rd) rdy = False;
    if (exec2wb.notEmpty && rs1 != 0 && rs1 == exec2wb.first.req.instr.rd) rdy = False;
    if (exec2wb.notEmpty && rs2 != 0 && rs2 == exec2wb.first.req.instr.rd) rdy = False;
    stall <= !rdy;
  endrule

  rule rr if (!stall);
    let req = decode2rr.first;
    let rs1 = req.instr.rs1 == 0 ? 0 : rf.sub(req.instr.rs1);
    let rs2 = req.instr.rs2 == 0 ? 0 : rf.sub(req.instr.rs2);

    //$display("cycle: %0d pc: %h", cycle, req.pc);
    if (req.instr.opcode == Err) begin
      $display("error at pc: %h raw: %h", req.pc, req.instr.raw);
      $finish;
    end

    instret_r <= instret_r + 1;

    decode2rr.deq;
    rr2exec.enq(AluRequest{
      instr: req.instr,
      pc: req.pc,
      rs1: rs1,
      rs2: rs2
    });
  endrule

  Reg#(Bool) division <- mkReg(False);
  DivServer divider <- mkDivServer;

  rule exec if (!rr2exec.first.instr.isMemAccess);
    let req = rr2exec.first;
    AluResponse resp = execAlu(req,m_ext);

    let op = req.instr.opcode;
    if (m_ext && (op == Div || op == Divu || op == Rem || op == Remu)) begin
      divider.enter(DivRequest{
        isSigned: op == Div || op == Rem,
        rem: op == Rem || op == Remu,
        x1: req.rs1,
        x2: req.rs2
      });
      division <= True;
    end

    // Redirect the pipeline
    if (req.instr.isBranch) begin
      if (canFetch[0]) begin $display("BRANCH ERROR"); $finish; end
      canFetch[0] <= True;
      pc[0] <= resp.pc;
    end

    rr2exec.deq;
    exec2wb.enq(ExecToWB{
      resp: resp,
      req: req
    });
  endrule

  rule wb if (!exec2wb.first.req.instr.isMemAccess && (!division || divider.valid));
    let req = exec2wb.first;
    rf.upd(req.req.instr.rd, division ? divider.response : req.resp.rd);
    division <= False;
    exec2wb.deq;
  endrule

  interface DMemPort dmem;
    method Bool valid = rr2exec.notEmpty && rr2exec.first.instr.isMemAccess;

    method DMemRequest request;
      let req = rr2exec.notEmpty ? rr2exec.first : ?;

      let lsu = getLsuRequest(req);
      let data = lsuRequestData(lsu);
      let mask = lsuRequestMask(lsu);
      let resp = execAlu(req,m_ext);

      if (req.instr.opcode == Store) return DMemRequest{addr: lsu.address, data: data, mask: mask};
      else return DMemRequest{addr: lsu.address, data: ?, mask: 0};
    endmethod

    method Action deq if (rr2exec.first.instr.isMemAccess);
      let req = rr2exec.first;
      let resp = execAlu(req,m_ext);

      rr2exec.deq;
      exec2wb.enq(ExecToWB{
        resp: resp,
        req: req
      });
    endmethod

    method Action respond(Bit#(32) resp) if (exec2wb.first.req.instr.isMemAccess);
      let req = exec2wb.first;
      let lsu = getLsuRequest(req.req);
      rf.upd(req.req.instr.rd, lsuRequestRd(lsu, resp));
      exec2wb.deq;
    endmethod
  endinterface

  method ActionValue#(Bit#(32)) imemReq if (canFetch[1]);
    fetch2decode.enq(FetchToDecode{pc:pc[1]});
    canFetch[1] <= False;
    pc[1] <= pc[1]+4;
    return pc[1];
  endmethod

  method Action imemResp(Bit#(32) raw);
    RvInstr instr = decodeRvInstr(raw);
    canFetch[0] <= !instr.isBranch;

    decode2rr.enq(DecodeToRR{pc: fetch2decode.first.pc, instr: instr});
    fetch2decode.deq;
  endmethod

  method instret = instret_r;
endmodule

`ifdef BSIM
import "BDPI" function Action clear_graph();
import "BDPI" function Action render_graph();
import "BDPI" function Action color_graph(Bit#(8) r, Bit#(8) g, Bit#(8) b);
import "BDPI" function Action draw_graph
  (Bit#(32) x, Bit#(32) y, Bit#(32) scale_x, Bit#(32) scale_y);
`else
function Action clear_graph() = noAction;
function Action render_graph() = noAction;
function Action color_graph(Bit#(8) r, Bit#(8) g, Bit#(8) b) = noAction;
function Action draw_graph
  (Bit#(32) x, Bit#(32) y, Bit#(32) scale_x, Bit#(32) scale_y) = noAction;
`endif

(* synthesize *)
module mkTestMicroRV(Empty);
  let rv <- mkMicroRV(True);
  Integer mem_size = 'h8000 / 4;
  BRAM_DUAL_PORT#(Bit#(32), Bit#(32)) imem <- mkBRAMCore2Load(mem_size, False, "Mem.hex", False);
  BRAM_DUAL_PORT_BE#(Bit#(32), Bit#(32), 4) dmem <-
    mkBRAMCore2BELoad(mem_size, False, "Mem.hex", False);

  RegFile#(Bit#(32), Bit#(8)) samples <- mkRegFileLoad("samples.hex", 0, 941000);
  Reg#(Bit#(32)) sample_count <- mkReg(0);

  CarrierDemodulation demodulation <- mkCarrierDemodulation;
  Synchronizer synchronizer <- mkSynchronizer;

  ConvDecoder viterbi_decoder <- mkConvDecoder;
  Reg#(Maybe#(DataRate)) viterbi_rate <- mkRegU;
  Reg#(Bit#(32)) viterbi_seq_lsb <- mkRegU;
  Reg#(Bit#(2)) viterbi_state <- mkReg(0);

  rule send_sample;
    demodulation.put(unpack(samples.sub(sample_count)));
    sample_count <= sample_count + 1;
    if (sample_count > 941000) $finish;
  endrule

  rule to_sync;
    let sample <- demodulation.get;
    synchronizer.put_sample(sample);
  endrule

  rule imem_req;
    let pc <- rv.imemReq;
    imem.a.put(False, (pc - 'h8000_0000) >> 2, ?);
  endrule

  rule imem_resp;
    rv.imemResp(imem.a.read);
  endrule

  Reg#(Bit#(32)) cycle <- mkReg(0);
  rule cycle_step; cycle <= cycle + 1; endrule

  Reg#(Maybe#(Bit#(32))) mmioResp <- mkReg(Invalid);

  Reg#(Bit#(32)) draw_graph_x <- mkReg(0);
  Reg#(Bit#(32)) draw_graph_y <- mkReg(0);
  Reg#(Bit#(32)) draw_graph_scale_x <- mkReg(0);
  Reg#(Bit#(2)) draw_graph_state <- mkReg(0);

  rule dmem_req;
    rv.dmem.deq;
    let op = rv.dmem.request;
    if (op.addr == 'h1000_0000) begin
      $write("%c", op.data[7:0]);
      $fflush(stdout);
    end else if (op.addr == 'h1000_0004) begin
      mmioResp <= Valid(cycle);
    end else if (op.addr == 'h1000_0008) begin
      mmioResp <= Valid(rv.instret);
    end else if (op.addr == 'h1000_000C) begin
      if (op.mask == 0) begin
        match {.rel, .img} <- synchronizer.get_ofdm_sample;
        mmioResp <= Valid({pack(rel), pack(img)});
      end else begin
        synchronizer.back_to_idle;
      end
    end else if (op.addr == 'h1000_0010) begin
      clear_graph();
    end else if (op.addr == 'h1000_0014) begin
      render_graph();
    end else if (op.addr == 'h1000_0018) begin
      color_graph(op.data[23:16], op.data[15:8], op.data[7:0]);
    end else if (op.addr == 'h1000_001C) begin
      if (draw_graph_state == 0) draw_graph_x <= op.data;
      if (draw_graph_state == 1) draw_graph_y <= op.data;
      if (draw_graph_state == 2) draw_graph_scale_x <= op.data;
      if (draw_graph_state == 3)
        draw_graph(draw_graph_x, draw_graph_y, draw_graph_scale_x, op.data);
      draw_graph_state <= draw_graph_state + 1;
    end else if (op.addr == 'h1000_0020) begin
      if (op.mask == 0) begin
        if (viterbi_decoder.canGet) begin
          let ret <- viterbi_decoder.get;
          mmioResp <= Valid({0,ret});
        end else begin
          mmioResp <= Valid(-1);
        end
      end else begin
        viterbi_state <= viterbi_state == 2 ? 0 : viterbi_state+1;
        if (viterbi_state == 0)
          viterbi_rate <= op.data == 0 ? Invalid : Valid(unpack(truncate(op.data)));
        if (viterbi_state == 1) viterbi_seq_lsb <= op.data;
        if (viterbi_state == 2)
          viterbi_decoder.put(viterbi_rate, {truncate(op.data), viterbi_seq_lsb});
      end
    end else begin
      dmem.a.put(op.mask, (op.addr-'h8000_0000) >> 2, op.data);
      mmioResp <= Invalid;
    end
  endrule

  rule dmem_resp;
    if (mmioResp matches tagged Valid .r) rv.dmem.respond(r);
    else rv.dmem.respond(dmem.a.read);
  endrule
endmodule

//(* synthesize *)
//module mkTest(MicroRV);
//  let ifc <- mkMicroRV(True);
//  return ifc;
//endmodule
