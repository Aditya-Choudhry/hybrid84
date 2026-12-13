// One vector issue port, one buffered instruction per warp and tagged vector loads.
// Instruction memory is combinational. Respond exactly once to each accepted load,
// at least one cycle after request acceptance. A store commits on its handshake.
module simt84 #(parameter integer LANES=2, WARPS=4, localparam IW=(WARPS>1?$clog2(WARPS):1)) (
  input wire clk,rst,start,
  input wire [83:0] entry_pc, warp_base, warp_count,
  output reg busy, done, fault,
  output wire [83:0] fetch_pc, input wire [83:0] fetch_word,
  output wire req_valid, req_write, input wire req_ready,
  output wire [IW-1:0] req_warp, input wire [IW-1:0] rsp_warp,
  output wire [2:0] req_bar, input wire [2:0] rsp_bar,
  output wire [LANES-1:0] req_mask,
  output wire [84*LANES-1:0] req_addr, req_data,
  input wire rsp_valid, input wire [84*LANES-1:0] rsp_data
);
  localparam [5:0] END_OP=0, LI=1, GID=2, ADD=3, LD=4, ST=5, SETLT=6;
  reg [WARPS-1:0] live, filled;
  reg [83:0] pc[0:WARPS-1], head[0:WARPS-1], base;
  reg [3:0] delay_count[0:WARPS-1];
  reg [5:0] pending[0:WARPS-1];
  reg [3:0] dest[0:WARPS-1][0:5];
  reg [LANES-1:0] load_mask[0:WARPS-1][0:5];
  reg [83:0] rf[0:WARPS-1][0:15][0:LANES-1];
  reg [LANES-1:0] pred[0:WARPS-1][0:6];
  reg [1:0] reuse_valid[0:WARPS-1];
  reg [3:0] reuse_tag[0:WARPS-1][0:1];
  reg [LANES*84-1:0] reuse_data[0:WARPS-1][0:1];
  reg [IW-1:0] priority_warp, locked_warp;
  reg locked;
  wire [WARPS-1:0] eligible;
  wire [WARPS-1:0] outstanding;
  for(genvar w=0;w<WARPS;w++) begin: decode
    assign outstanding[w]=|pending[w];
    wire [83:0] ins=head[w];
    wire [5:0] op=ins[5:0];
    wire [3:0] rd=ins[9:6], ra=ins[13:10], rb=ins[17:14];
    wire [2:0] wb=ins[29:27], read_bar=ins[32:30];
    wire reads_a=op==ADD || op==LD || op==ST || op==SETLT;
    wire reads_b=op==ADD || op==ST || op==SETLT;
    wire writes_d=op==LI || op==GID || op==ADD || op==LD;
    wire [5:0] blocked;
    for(genvar b=0;b<6;b++) begin: scoreboard
      assign blocked[b]=pending[w][b] && (op==END_OP || ins[33+b] || read_bar==3'(b) ||
        (op==LD && wb==3'(b)) || (reads_a && ra!=0 && dest[w][b]==ra) ||
        (reads_b && rb!=0 && dest[w][b]==rb) || (writes_d && rd!=0 && dest[w][b]==rd));
    end
    assign eligible[w]=live[w] && filled[w] && delay_count[w]==0 && blocked==0;
  end
  reg [IW-1:0] issue_w;
  reg issue_found;
  always @* begin
    issue_w=0; issue_found=0;
    for(int i=0;i<WARPS;i++) begin
      if(!issue_found && eligible[(32'(priority_warp)+i)%WARPS]) begin
        issue_w=IW'((32'(priority_warp)+i)%WARPS); issue_found=1;
      end
    end
    if(locked) begin issue_w=locked_warp; issue_found=1; end
  end
  wire [83:0] inst=head[issue_w];
  wire [5:0] op=inst[5:0];
  wire [3:0] rd=inst[9:6],ra=inst[13:10],rb=inst[17:14];
  wire [2:0] guard_id=inst[20:18],wb=inst[29:27];
  wire [83:0] imm={{41{inst[83]}},inst[83:41]};
  wire [LANES-1:0] mask=(guard_id==7 ? {LANES{1'b1}} : pred[issue_w][guard_id]) ^ {LANES{inst[21]}};
  wire bad=op>SETLT || (op==LD && wb>=6) || (op==SETLT && rd>=7) || inst[32:30]==6;
  wire memory_op=op==LD || op==ST;
  assign req_valid=busy && !rst && issue_found && memory_op && (|mask) && !bad;
  assign req_write=op==ST;
  assign req_mask=mask;
  assign req_warp=issue_w;
  assign req_bar=wb;
  wire fire=busy && issue_found && (!req_valid || req_ready);
  wire response = busy && rsp_valid && 32'(rsp_warp)<WARPS && rsp_bar<6 &&
                  pending[rsp_warp][rsp_bar];
  wire [LANES*84-1:0] a_vec,b_vec;
  for(genvar l=0;l<LANES;l++) begin: operands
    wire hit_a=reuse_valid[issue_w][0] && ra==reuse_tag[issue_w][0];
    wire hit_b=reuse_valid[issue_w][1] && rb==reuse_tag[issue_w][1];
    wire [83:0] a=ra==0 ? 0 : hit_a ? reuse_data[issue_w][0][84*l+:84] : rf[issue_w][ra][l];
    wire [83:0] b=rb==0 ? 0 : hit_b ? reuse_data[issue_w][1][84*l+:84] : rf[issue_w][rb][l];
    assign a_vec[84*l+:84]=a;
    assign b_vec[84*l+:84]=b;
    assign req_addr[84*l+:84]=a+imm;
    assign req_data[84*l+:84]=req_write ? b : 84'd0;
  end
  reg fetch_found;
  reg [IW-1:0] fetch_w;
  always @* begin
    fetch_found=0; fetch_w=0;
    for(int i=0;i<WARPS;i++) if(!fetch_found && live[i] && !filled[i]) begin
      fetch_found=1; fetch_w=IW'(i);
    end
    if(!fetch_found && fire && !bad && op!=END_OP) begin fetch_found=1; fetch_w=issue_w; end
  end
  assign fetch_pc=pc[fetch_w];
  wire writes=(op==LI || op==GID || op==ADD) && rd!=0 && (|mask);
  always @(posedge clk) begin
    if(rst) begin
      busy<=0; done<=0; fault<=0; live<=0; filled<=0; locked<=0; priority_warp<=0;
    end else if(start && !busy) begin
      base<=warp_base; busy<=warp_count!=0 && warp_count<=84'(WARPS);
      done<=warp_count==0 || warp_count>84'(WARPS); fault<=warp_count>84'(WARPS);
      filled<=0; priority_warp<=0; locked<=0;
      for(int w=0;w<WARPS;w++) begin
        live[w]<=84'(w)<warp_count; pc[w]<=entry_pc; pending[w]<=0;
        delay_count[w]<=0; reuse_valid[w]<=0;
        for(int p=0;p<7;p++) pred[w][p]<=0;
      end
    end else begin
      done<=0;
      if(busy) begin
        if(live==0 && outstanding==0) begin busy<=0; done<=1; end
        for(int w=0;w<WARPS;w++) if(delay_count[w]!=0) delay_count[w]<=delay_count[w]-1'b1;
        if(req_valid && !req_ready) begin locked<=1; locked_warp<=issue_w; end
        if(response) begin
          pending[rsp_warp][rsp_bar]<=0;
          for(int l=0;l<LANES;l++)
            if(load_mask[rsp_warp][rsp_bar][l] && dest[rsp_warp][rsp_bar]!=0)
              rf[rsp_warp][dest[rsp_warp][rsp_bar]][l]<=rsp_data[84*l+:84];
        end
        if(fire) begin
          locked<=0;
          priority_warp<=inst[26] ? IW'((32'(issue_w)+1)%WARPS) : issue_w;
          delay_count[issue_w]<=inst[25:22];
          filled[issue_w]<=0;
          if(bad) begin fault<=1; live[issue_w]<=0; end
          else if(op==END_OP) live[issue_w]<=0;
          else begin
            if(req_valid && op==LD) begin
              pending[issue_w][wb]<=1; dest[issue_w][wb]<=rd; load_mask[issue_w][wb]<=mask;
            end
            for(int l=0;l<LANES;l++) if(mask[l]) begin
              if(op==SETLT) pred[issue_w][rd[2:0]][l]<=
                $signed(a_vec[84*l+:84])<$signed(b_vec[84*l+:84]);
              if(writes) case(op)
                LI: rf[issue_w][rd][l]<=imm;
                GID: rf[issue_w][rd][l]<=(base+84'(issue_w))*84'(LANES)+84'(l);
                default: rf[issue_w][rd][l]<=a_vec[84*l+:84]+b_vec[84*l+:84];
              endcase
            end
            for(int s=0;s<2;s++) begin
              if(inst[39+s]) begin
                reuse_tag[issue_w][s]<=s==0 ? ra : rb;
                reuse_data[issue_w][s]<=s==0 ? a_vec : b_vec;
                reuse_valid[issue_w][s]<=1;
              end
              if(writes && rd==(inst[39+s] ? (s==0 ? ra : rb) : reuse_tag[issue_w][s]))
                reuse_valid[issue_w][s]<=0;
            end
          end
        end
        // Invalidate both collectors on a returning load, including a fill this edge.
        if(response) reuse_valid[rsp_warp]<=0;
        if(fetch_found) begin
          head[fetch_w]<=fetch_word; pc[fetch_w]<=pc[fetch_w]+1'b1; filled[fetch_w]<=1;
        end
      end
    end
  end
endmodule
