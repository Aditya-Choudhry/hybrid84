// Mode 0 INT8, 1 packed INT4, 2 packed E2M1, 3 E4M3FN, 4 E5M2,
// 5 E2M3, 6 E3M2, 7 IEEE binary16 (one value per adjacent byte pair).
module mx_product #(parameter EVEN=1) (
  input wire clk, take, align_en, input wire [2:0] fmt,
  input wire [15:0] a,b, output reg signed [87:0] value, output reg [2:0] flags
);
  typedef struct packed {
    logic neg, nan_value, inf_value;
    logic signed [6:0] power;
    logic [10:0] mant;
  } operand;
  function automatic [20:0] decode(input [15:0] v,input [2:0] mode);
    reg neg,nan_value,inf_value;
    reg signed [6:0] power;
    reg [10:0] mant;
    reg [4:0] e;
    reg [9:0] f;
    reg [3:0] m;
    reg signed [6:0] bias;
    begin
      neg=0; nan_value=0; inf_value=0; power=0; mant=0; e=0; f=0; m=0; bias=0;
      case(mode)
        0: begin neg=v[7]; mant={3'b0,(v[7] ? 8'(-v[7:0]) : v[7:0])}; end
        1: begin neg=v[3]; mant={7'b0,(v[3] ? 4'(-v[3:0]) : v[3:0])}; end
        2: begin neg=v[3]; e={3'b0,v[2:1]}; f={9'b0,v[0]}; m=1; bias=1; end
        3: begin neg=v[7]; e={1'b0,v[6:3]}; f={7'b0,v[2:0]}; m=3; bias=7;
                 nan_value=v[6:0]==7'h7f; end
        4: begin neg=v[7]; e=v[6:2]; f={8'b0,v[1:0]}; m=2; bias=15;
                 nan_value=e==31 && f!=0; inf_value=e==31 && f==0; end
        5: begin neg=v[5]; e={3'b0,v[4:3]}; f={7'b0,v[2:0]}; m=3; bias=1; end
        6: begin neg=v[5]; e={2'b0,v[4:2]}; f={8'b0,v[1:0]}; m=2; bias=3; end
        7: begin neg=v[15]; e=v[14:10]; f=v[9:0]; m=10; bias=15;
                 nan_value=e==31 && f!=0; inf_value=e==31 && f==0; end
      endcase
      if(mode>=2) begin
        mant={1'b0,f} | ((e!=0 ? 11'd1 : 11'd0)<<m);
        power=(e!=0 ? $signed({2'b0,e}) : 7'sd1)-bias-$signed({3'b0,m});
      end
      
      decode=(mode==7 && !EVEN) ? 21'd0 : {neg,nan_value,inf_value,power,mant};
    end
  endfunction
  // E2M1 values in units of 1/2. INT4 values in units of one.
  function automatic signed [4:0] upper(input [3:0] v,input [2:0] mode);
    reg [3:0] mag;
    begin
      case(v[2:0])
        0:mag=0; 1:mag=1; 2:mag=2; 3:mag=3;
        4:mag=4; 5:mag=6; 6:mag=8; 7:mag=12;
      endcase
      case(mode)
        1:upper=$signed({v[3],v});
        2:upper=v[3] ? -$signed({1'b0,mag}) : $signed({1'b0,mag});
        default:upper=0;
      endcase
    end
  endfunction
  wire operand da=decode(a,fmt), db=decode(b,fmt);
  wire sign_ab=da.neg^db.neg;
  wire inf_ab=da.inf_value || db.inf_value;
  reg [21:0] magnitude;
  reg negative, fp4;
  reg [6:0] shift;
  reg signed [9:0] extra;
  reg [2:0] exceptions;
  wire signed [87:0] aligned=$signed({66'b0,magnitude}) <<< shift;
  wire signed [87:0] second={{78{extra[9]}},extra};
  always @(posedge clk) begin
    if(take) begin
      magnitude<=da.mant*db.mant; negative<=sign_ab;
      shift<=7'd48+da.power+db.power;
      extra<=upper(a[7:4],fmt)*upper(b[7:4],fmt); fp4<=fmt==2;
      exceptions<={da.nan_value || db.nan_value || (inf_ab && (da.mant==0 || db.mant==0)),
                   inf_ab && !sign_ab,inf_ab && sign_ab};
    end
    if(align_en) begin
      value<=(negative ? -aligned : aligned)+(second <<< (fp4 ? 46 : 48));
      flags<=exceptions;
    end
  end
endmodule

module mx_dot #(parameter integer N=16) (
  input wire clk,rst,in_valid,input wire [2:0] fmt,
  input wire [8*N-1:0] a,b,input wire [7:0] a_scale,b_scale,
  output reg out_valid,output reg [31:0] result
);
  localparam L=$clog2(N), LAST=L+1;
  reg [LAST:0] valid;
  reg signed [9:0] scale[0:LAST];
  reg [LAST:0] int_mode,bad_scale;
  wire signed [87:0] sums[0:2*N-2];
  wire [2:0] flags[0:2*N-2];
  for(genvar k=0;k<N;k=k+1) begin: products
    wire [15:0] lhs,rhs;
    if(k%2==0) begin
      assign lhs=a[8*k+:16]; assign rhs=b[8*k+:16];
    end else begin
      assign lhs={8'b0,a[8*k+:8]}; assign rhs={8'b0,b[8*k+:8]};
    end
    mx_product #(.EVEN(k%2==0)) mul(.clk,.take(in_valid),.align_en(valid[0]),.fmt,
      .a(lhs),.b(rhs),.value(sums[N-1+k]),.flags(flags[N-1+k]));
  end
  for(genvar level=0;level<L;level=level+1) begin: reduction
    for(genvar j=0;j<(N>>(level+1));j=j+1) begin: nodes
      localparam ID=(N>>(level+1))-1+j;
      reg signed [87:0] accum;
      reg [2:0] status;
      always @(posedge clk) if(valid[level+1]) begin
        accum<=sums[2*ID+1]+sums[2*ID+2];
        status<=flags[2*ID+1]|flags[2*ID+2];
      end
      assign sums[ID]=accum; assign flags[ID]=status;
    end
  end
  // The exact dot is expressed in units of 2^-48. Apply both scale powers
  // once, then round to nearest, ties to even, including gradual underflow.
  function automatic [31:0] binary32(input signed [87:0] v,input signed [9:0] sc,input [2:0] ex);
    reg [87:0] mag;
    reg [24:0] sig;
    reg guard_bit,sticky;
    integer msb,exp2,discard;
    begin
      mag=v[87] ? -v : v;
      msb=0;
      for(integer i=0;i<88;i=i+1) if(mag[i]) msb=i;
      exp2=msb+32'($signed(sc))-48;
      discard=(exp2 < -126 ? -126 : exp2)-23-32'($signed(sc))+48;
      sig=0; guard_bit=0; sticky=0;
      if(discard<=0) sig=25'(mag << (-discard));
      else if(discard<=88) begin
        sig=25'(mag>>discard);
        guard_bit=mag[discard-1];
        sticky=|(mag & ((88'd1<<(discard-1))-1'b1));
      end
      if(guard_bit && (sticky || sig[0])) sig=sig+1'b1;
      if(sig[24]) begin sig=sig>>1; exp2=exp2+1; end
      if(ex[2] || (&ex[1:0])) binary32=32'h7fc00000;
      else if(|ex[1:0]) binary32={ex[0],8'hff,23'd0};
      else if(mag==0) binary32=0;
      else if(exp2>127) binary32={v[87],8'hff,23'd0};
      else if(exp2 < -126) binary32={v[87],7'd0,sig[23:0]};
      else binary32={v[87],8'(exp2+127),sig[22:0]};
    end
  endfunction
  always @(posedge clk) begin
    if(rst) begin valid<=0; out_valid<=0; end
    else begin
      valid<={valid[LAST-1:0],in_valid}; out_valid<=valid[LAST];
      if(in_valid) begin
        scale[0]<=$signed({2'b0,a_scale})+$signed({2'b0,b_scale})-10'sd254;
        bad_scale[0]<=(&a_scale)||(&b_scale); int_mode[0]<=fmt<2;
      end
      for(integer s=1;s<=LAST;s=s+1) if(valid[s-1]) begin
        scale[s]<=scale[s-1]; bad_scale[s]<=bad_scale[s-1]; int_mode[s]<=int_mode[s-1];
      end
      if(valid[LAST]) result<=int_mode[LAST] ? sums[0][79:48] :
          binary32(sums[0],scale[LAST],flags[0]|{bad_scale[LAST],2'b0});
    end
  end
endmodule
