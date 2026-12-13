# Hybrid84 execution contract

## Packed instruction images

Scalar programs and SIMT kernels occupy separate instruction memories. In each, the PC counts instruction slots. A fetch pair holds slot 2i in bits 83–0 and slot 2i+1 in bits 167–84. The pair is stored little-endian in exactly 21 bytes, with byte 10 shared by the two instructions. An odd final instruction takes 11 bytes. A memory adapter must zero-fill the missing half of a final fetch pair. A branch may target either slot. The two combinational instruction ports return the pair at the addressed pair index. The core has no instruction-cache miss protocol.

## Scalar word

| Bits | Field |
| --- | --- |
| 83–32 | Signed 52-bit immediate |
| 31–25 | Function 7 |
| 24–20, 19–15 | Source 2, source 1 |
| 14–12, 11–7, 6–0 | Function 3, destination, opcode |

R0 reads as zero. Other scalar registers require initialization. Arithmetic wraps modulo 2⁸⁴. Opcode 0x33 selects register ALU operations and 0x13 selects immediate operations. Function 3 values 0–7 select ADD, SLL, SLT, SLTU, XOR, SRL, OR, AND. Register SUB and arithmetic right shift use function 7 = 0x20. Shifts take the low seven bits of the count. LUI (0x37) and AUIPC (0x17) shift the immediate left by 12. Branches (0x63) support EQ, NE, LT, GE, LTU and GEU. JAL (0x6f) and JALR (0x67) write the following slot index. PC-relative displacements count instruction slots.

The scalar data port uses byte addresses and four byte enables on a 32-bit transport. Loads (0x03) and stores (0x23) use base + signed immediate. Function 3 values 0, 1, 2 and 3 select byte, halfword, word and 84-bit values. Load-only functions 4, 5 and 6 zero-extend byte, halfword and word values. The full-width operation requires four-byte alignment and issues three handshakes. It occupies 11 bytes, with a zero padding nibble on store and a masked twelfth byte. Requests remain stable until ready. Multi-beat transfers require ordinary memory with no faults or competing atomicity requirement.

| Opcode 0x0b, function 7 = 0 | Operation |
| --- | --- |
| Function 3 = 0 | WSET writes source 2's low byte to weight index source 1, in row-major order |
| 1 or 5 | MXRUN streams source 1 rows, selects signed INT8 or packed signed INT4 respectively, returns the count in the destination |
| 2 | SAMPLE waits for an external valid p-bit and writes its value to the destination |
| 3 | LAUNCH executes a SIMT kernel at source 1's slot using source 2 resident warps and the immediate as base warp ID. It returns the warp count and waits for completion |
| 4 | With function 7 = 0, run the banked tensor mesh. Source 1 selects local rows per mesh row, immediate 0–7 selects the precision, and the destination receives the row count on completion. See [tensor formats and bank addressing](TENSOR.md). |

A zero-length matrix run or launch completes without taking input rows or issuing warp instructions. Bad opcodes and invalid launches halt the scalar core with cause 2. Misaligned loads/stores report 4/6. SYSTEM (0x73) with all other fields zero reports cause 8, or 3 with immediate 1. Output trap PC is the faulting scalar slot. Reset restarts fetching.

## SIMT word

| Bits | Encoding |
| --- | --- |
| 83–41 | Signed 43-bit literal or vector element offset |
| 40–39 | Copy source B / A into the corresponding operand reuse slot |
| 38–33 | Six-bit wait mask |
| 32–30 | Additional read wait barrier, 0–5 or 7 for none |
| 29–27 | Load's completion barrier, 0–5. The encoder defaults to 7 on other ops |
| 26 | Yield issue priority to the next eligible warp |
| 25–22 | Number of subsequent cycles this warp must skip |
| 21, 20–18 | Invert guard, predicate 0–6 or 7 for unconditional |
| 17–14, 13–10, 9–6 | Source B, source A, destination |
| 5–0 | END=0, LI=1, GID=2, ADD=3, LD=4, ST=5, SETLT=6 |

Each of 16 vector registers holds one 84-bit value per lane. R0 reads as zero. Predicate registers start clear. GID produces (base warp + warp index) × lane count + lane index. ADD wraps, and SETLT performs signed comparison. Predication applies to lane effects. END terminates a warp regardless of the guard. Each load reserves one barrier until its tagged response is consumed. The read wait field adds one required completion to the wait mask. The implementation checks register hazards independently. Reads and writes can use reuse copies while valid. Result writes invalidate affected copies and a returning load invalidates both copies in that warp.

Vector memory addresses are **84-bit element indices**. LD and ST use source A + immediate per lane. ST takes data from B. The sink commits enabled store lanes on request acceptance. Each accepted nonempty LD must produce exactly one vector response, tagged with the original warp and barrier, at least one cycle after acceptance. Responses may return out of order. This synchronous interface accepts at most one response per cycle and has no response backpressure. External adapters provide memory ordering, arbitration and any byte-level packing. Kernel END waits for that warp's outstanding loads. Once all warps finish and outstanding loads drain, the scalar launch retires. A malformed kernel flags a launch fault. Stores already accepted remain committed.

Use `tools/assemble.py scalar program.json output.bin` for scalar fields named by `tools/encoding.py`, or `tools/assemble.py simt kernel.json output.bin` for named SIMT opcodes and scheduling fields. The sample in `examples/add.simt.json` encodes six instructions in 63 bytes.
