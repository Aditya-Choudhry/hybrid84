// Single-issue IF/ID/EX/MEM/WB pipeline, custom 84-bit instruction slots.
// The instruction port is combinational. The data port completes a word
// transaction on valid && ready; byte enables and address[1:0] select lanes.
module hybrid_core #(parameter integer N=2, parameter [83:0] RESET_PC=0,
  parameter integer WARPS=4, MX_ENABLE=1, MX_N=16, MX_X=2, MX_Y=2, MX_DEPTH=64,
  localparam IW=(WARPS>1?$clog2(WARPS):1)) (
  input wire clk, rst,
  output wire [83:0] imem_pair_addr, input wire [167:0] imem_pair,
  output wire mem_valid, mem_write, output wire [83:0] mem_addr, output wire [31:0] mem_wdata,
  output wire [3:0] mem_mask, input wire mem_ready, input wire [31:0] mem_rdata,
  output reg mode_sel,
  input wire row_valid, output wire row_ready, input wire [8*N-1:0] row_data,
  output wire out_valid, input wire out_ready, output wire [84*N-1:0] out_data,
  input wire pbit_valid, pbit_data, output wire pbit_ready,
  output wire halted, output reg [3:0] trap_cause, output reg [83:0] trap_pc,
  output wire [83:0] simt_imem_pair_addr, input wire [167:0] simt_imem_pair,
  output wire simt_req_valid,simt_req_write,input wire simt_req_ready,
  output wire [IW-1:0] simt_req_warp,input wire [IW-1:0] simt_rsp_warp,
  output wire [2:0] simt_req_bar,input wire [2:0] simt_rsp_bar,
  output wire [N-1:0] simt_req_mask,
  output wire [N*84-1:0] simt_req_addr,simt_req_data,
  input wire simt_rsp_valid,input wire [N*84-1:0] simt_rsp_data,
  input wire mx_host_valid,output wire mx_host_ready,input wire [1:0] mx_host_space,
  input wire [15:0] mx_host_bank,mx_host_index,input wire [8*MX_N-1:0] mx_host_data,
  input wire [7:0] mx_host_scale,output wire mx_host_reply,mx_host_error,
  output wire [32*MX_N-1:0] mx_host_result
);
  localparam [6:0] OP=7'h33, IMM=7'h13, LOAD=7'h03, STORE=7'h23,
    BR=7'h63, JAL=7'h6f, JALR=7'h67, LUI=7'h37, AUIPC=7'h17,
    FENCE=7'h0f, SYSTEM=7'h73, CUSTOM=7'h0b;
  reg [83:0] regs [0:31];
  reg [83:0] pc, d_pc, d_inst, x_pc, x_inst, x_a, x_b;
  reg d_valid, x_valid, m_valid, w_valid, stopping;
  reg m_load, m_store, m_wide;
  reg [1:0] beat;
  reg [63:0] load_lo;
  reg [2:0] m_f3;
  reg [4:0] m_rd, w_rd;
  reg [83:0] m_value, m_data, w_value;
  assign imem_pair_addr = pc >> 1;
  wire [83:0] imem_data = pc[0] ? imem_pair[167:84] : imem_pair[83:0];
  assign halted = stopping && !m_valid && !w_valid;
  wire [6:0] op = x_inst[6:0];
  wire [2:0] f3 = x_inst[14:12];
  wire [6:0] f7 = x_inst[31:25];
  wire [83:0] immediate = {{32{x_inst[83]}},x_inst[83:32]};
  wire [83:0] imm_u = immediate << 12;
  wire [83:0] alu_a = op == AUIPC ? x_pc : x_a;
  wire [83:0] alu_b = op == AUIPC ? imm_u :
                      (op == IMM || op == LOAD || op == STORE || op == JALR) ? immediate : x_b;
  wire subtract = op == OP && f3 == 0 && f7 == 7'h20;
  wire [83:0] alu_sum;
  wire data_stall = mem_valid && (!mem_ready || (m_wide && beat != 2));

  reg [83:0] issued, delivered;
  wire input_open = issued < x_a;
  wire array_ready;
  assign row_ready = input_open && array_ready;
  wire final_row = mode_sel && out_valid && out_ready && delivered == x_a-1;
  wire is_run = op == CUSTOM && (f3 == 1 || f3 == 5) && f7 == 0;
  wire is_sample = op == CUSTOM && f3 == 2 && f7 == 0;
  wire is_launch = op == CUSTOM && f3 == 3 && f7 == 0;
  wire is_tensor = op == CUSTOM && f3 == 4 && f7 == 0;
  wire tensor_legal = MX_ENABLE!=0 && x_a<=84'(MX_DEPTH) && immediate<=7;
  wire tensor_wait = is_tensor && tensor_legal && x_a!=0;
  wire tensor_busy,tensor_done;
  if(MX_ENABLE!=0) begin: wide_tensor
    mx_cluster #(.N(MX_N),.X(MX_X),.Y(MX_Y),.DEPTH(MX_DEPTH)) engine(
      .clk,.rst,.start(x_valid && tensor_wait && !rst && !data_stall && !tensor_busy && !tensor_done),
      .fmt(immediate[2:0]),.rows(x_a[15:0]),.busy(tensor_busy),.done(tensor_done),
      .host_valid(mx_host_valid),.host_ready(mx_host_ready),.host_space(mx_host_space),
      .host_bank(mx_host_bank),.host_index(mx_host_index),.host_data(mx_host_data),
      .host_scale(mx_host_scale),.host_reply(mx_host_reply),.host_error(mx_host_error),
      .host_result(mx_host_result));
  end else begin: base_core
    assign {tensor_busy,tensor_done,mx_host_ready,mx_host_reply,mx_host_error}=0;
    assign mx_host_result=0;
  end
  wire simt_busy,simt_done,simt_fault;
  wire [83:0] simt_fetch_pc;
  assign simt_imem_pair_addr=simt_fetch_pc>>1;
  wire [83:0] simt_fetch_word=simt_fetch_pc[0] ? simt_imem_pair[167:84] : simt_imem_pair[83:0];
  simt84 #(.LANES(N),.WARPS(WARPS)) simt(
    .clk,.rst,.start(!rst && x_valid && is_launch && !data_stall && !simt_busy && !simt_done),
    .entry_pc(x_a),.warp_count(x_b),.warp_base(immediate),.busy(simt_busy),.done(simt_done),
    .fault(simt_fault),.fetch_pc(simt_fetch_pc),.fetch_word(simt_fetch_word),
    .req_valid(simt_req_valid),.req_write(simt_req_write),.req_ready(simt_req_ready),
    .req_warp(simt_req_warp),.req_bar(simt_req_bar),.req_mask(simt_req_mask),
    .req_addr(simt_req_addr),.req_data(simt_req_data),.rsp_warp(simt_rsp_warp),
    .rsp_bar(simt_rsp_bar),.rsp_valid(simt_rsp_valid),.rsp_data(simt_rsp_data));
  assign pbit_ready = !rst && x_valid && is_sample && !data_stall;
  wire ex_wait = x_valid && ((is_run && x_a != 0 && !final_row) ||
                              (is_sample && !pbit_valid) || (is_launch && !simt_done) ||
                              (tensor_wait && !tensor_done));
  wire start_matrix = !rst && x_valid && is_run && x_a != 0 && !data_stall && !mode_sel;
  wire load_weight = !rst && x_valid && op == CUSTOM && f3 == 0 && f7 == 0 &&
                     !data_stall && x_a < 84'(N*N);
  hybrid_array #(.N(N)) array(
    .clk(clk),.rst(rst),.matrix_mode(mode_sel),.packed4(mode_sel && f3 == 5),.cpu_a(alu_a),.cpu_b(alu_b),
    .cpu_sub(subtract),.cpu_value(alu_sum),.weight_write(load_weight),
    .weight_index(x_a[31:0]),.weight_data(x_b[7:0]),
    .row_valid(row_valid && input_open),.row_ready(array_ready),.row_data(row_data),
    .out_valid(out_valid),.out_ready(out_ready),.out_data(out_data));
  always @(posedge clk) begin
    if (rst || start_matrix) begin
      mode_sel <= !rst;
      issued <= 0;
      delivered <= 0;
    end else if (mode_sel) begin
      if (row_valid && row_ready) issued <= issued+1;
      if (out_valid && out_ready) delivered <= delivered+1;
      if (final_row) mode_sel <= 0;
    end
  end

  reg [83:0] result, target;
  reg redirect, writes_rd, illegal, trap;
  reg [3:0] cause;
  always @* begin
    result=alu_sum; writes_rd=1; redirect=0; target=x_pc+immediate;
    illegal=0; trap=0; cause=2;
    case (op)
      LUI: result=imm_u;
      AUIPC: result=alu_sum;
      OP, IMM: begin
        if (op == OP && f7 != 0 && !(f7 == 7'h20 && (f3 == 0 || f3 == 5))) illegal=1;
        case (f3)
          0: result=alu_sum;
          1: begin result=x_a << alu_b[6:0]; if (f7 != 0) illegal=1; end
          2: result={83'b0,$signed(x_a)<$signed(alu_b)};
          3: result={83'b0,x_a<alu_b};
          4: result=x_a ^ alu_b;
          5: begin
            if (f7 == 7'h20) result=$signed(x_a) >>> alu_b[6:0];
            else begin result=x_a >> alu_b[6:0]; if (f7 != 0) illegal=1; end
          end
          6: result=x_a | alu_b;
          7: result=x_a & alu_b;
        endcase
      end
      JAL, JALR: begin
        result=x_pc+1; redirect=1;
        target=op == JAL ? x_pc+immediate : alu_sum;
        if (op == JALR && f3 != 0) illegal=1;
      end
      BR: begin
        writes_rd=0;
        case (f3)
          0: redirect=x_a==x_b; 1: redirect=x_a!=x_b;
          4: redirect=$signed(x_a)<$signed(x_b); 5: redirect=$signed(x_a)>=$signed(x_b);
          6: redirect=x_a<x_b; 7: redirect=x_a>=x_b;
          default: illegal=1;
        endcase
      end
      LOAD, STORE: begin
        writes_rd=op == LOAD;
        if (f3 > 3 && !(op == LOAD && (f3 == 4 || f3 == 5 || f3 == 6))) illegal=1;
        if ((f3[1:0] == 1 && alu_sum[0]) || (f3 >= 2 && f3 != 4 && f3 != 5 && |alu_sum[1:0])) begin
          trap=1; cause=op == LOAD ? 4 : 6;
        end
      end
      FENCE: begin writes_rd=0; illegal=f3 != 0; end
      SYSTEM: begin
        writes_rd=0; trap=1;
        if (x_inst == {52'd1,32'h00000073}) cause=3;
        else if (x_inst == {52'd0,32'h00000073}) cause=8;
        else illegal=1;
      end
      CUSTOM: begin
        illegal=f7 != 0;
        case (f3)
          0: begin writes_rd=0; if (x_a >= 84'(N*N)) illegal=1; end
          1,5: result=x_a;
          2: result={83'b0,pbit_data};
          3: begin result=x_b; if (simt_done && simt_fault) illegal=1; end
          4: begin result=x_a; if(!tensor_legal) illegal=1; end
          default: illegal=1;
        endcase
      end
      default: illegal=1;
    endcase
    if (illegal) begin trap=1; cause=2; end
  end

  assign mem_valid = !rst && m_valid && (m_load || m_store);
  assign mem_write = m_store;
  assign mem_addr = {m_value[83:2],2'b00} + {80'b0,beat,2'b00};
  assign mem_wdata = m_wide ? (beat==0 ? m_data[31:0] : beat==1 ? m_data[63:32] : {12'b0,m_data[83:64]}) :
                              m_data[31:0] << {m_value[1:0],3'b000};
  assign mem_mask = m_wide ? (beat==2 ? 4'b0111 : 4'b1111) :
      ((m_f3[1:0] == 0) ? 4'b0001 : (m_f3[1:0] == 1) ? 4'b0011 : 4'b1111) << m_value[1:0];
  wire [31:0] shifted = mem_rdata >> {m_value[1:0],3'b000};
  reg [83:0] load_value;
  always @* case (m_f3)
    0: load_value={{76{shifted[7]}},shifted[7:0]};
    1: load_value={{68{shifted[15]}},shifted[15:0]};
    2: load_value={{52{shifted[31]}},shifted};
    3: load_value={mem_rdata[19:0],load_lo};
    4: load_value={76'b0,shifted[7:0]};
    5: load_value={68'b0,shifted[15:0]};
    default: load_value={52'b0,shifted};
  endcase

  wire [6:0] dop=d_inst[6:0];
  wire [4:0] rs1=d_inst[19:15], rs2=d_inst[24:20];
  wire uses1=dop==OP || dop==IMM || dop==LOAD || dop==STORE || dop==BR || dop==JALR || dop==CUSTOM;
  wire uses2=dop==OP || dop==STORE || dop==BR || (dop==CUSTOM && (d_inst[14:12]==0 || d_inst[14:12]==3));
  wire [4:0] x_rd=(x_valid && writes_rd) ? x_inst[11:7] : 0;
  function automatic conflict(input [4:0] rs);
    conflict = rs != 0 && (rs == x_rd || (m_valid && rs == m_rd));
  endfunction
  wire hazard=d_valid && ((uses1 && conflict(rs1)) || (uses2 && conflict(rs2)));
  function automatic [83:0] read_reg(input [4:0] rs);
    read_reg = rs == 0 ? 0 : (w_valid && w_rd == rs) ? w_value : regs[rs];
  endfunction

  always @(posedge clk) begin
    if (rst) begin
      pc<=RESET_PC; d_valid<=0; x_valid<=0; m_valid<=0; w_valid<=0;
      stopping<=0; trap_cause<=0; trap_pc<=0;
      beat<=0;
    end else begin
      if (mem_valid && mem_ready && m_wide) begin
        if (m_load && beat==0) load_lo[31:0]<=mem_rdata;
        if (m_load && beat==1) load_lo[63:32]<=mem_rdata;
        beat<=beat==2 ? 0 : beat+1'b1;
      end
      if (w_valid && w_rd != 0) regs[w_rd]<=w_value;
      w_valid<=m_valid && !data_stall;
      if (!data_stall) begin
        w_rd<=m_rd; w_value<=m_load ? load_value : m_value;
        m_valid<=x_valid && !ex_wait && !trap;
        m_value<=result; m_rd<=x_rd; m_data<=x_b;
        m_load<=op==LOAD; m_store<=op==STORE; m_f3<=f3; m_wide<=f3==3;
        if (!ex_wait) begin
          if (stopping || (x_valid && (trap || redirect))) begin
            d_valid<=0; x_valid<=0;
            if (x_valid && trap) begin
              stopping<=1; trap_pc<=x_pc; trap_cause<=cause;
            end else if (x_valid && redirect) pc<=target;
          end else if (hazard) x_valid<=0;
          else begin
            x_valid<=d_valid; x_inst<=d_inst; x_pc<=d_pc;
            x_a<=read_reg(rs1); x_b<=read_reg(rs2);
            d_valid<=1; d_pc<=pc; d_inst<=imem_data; pc<=pc+1;
          end
        end
      end
    end
  end
endmodule
