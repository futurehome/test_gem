#include "Vram_probe.h"
#include "verilated.h"
#include <cstdio>
static Vram_probe* d;
static void tick(){ d->clk=0; d->eval(); d->clk=1; d->eval(); }
int main(int argc,char**argv){
  Verilated::commandArgs(argc,argv); d=new Vram_probe;
  // write mem[1]=0x11111111, mem[2]=0x22222222
  d->wr_en=1; d->wbe=~0u;
  d->waddr=1; d->wdata=0x11111111; tick();
  d->waddr=2; d->wdata=0x22222222; tick();
  d->wr_en=0; d->wbe=0;
  // read addr 1 for one cycle, then addr 2 for one cycle, then idle 3
  d->raddr=1; tick();
  d->raddr=2; tick();
  d->raddr=0;
  for(int i=0;i<5;i++){ printf("cyc %d rdata=%08x\n", i, d->rdata); tick(); }
  d->final(); delete d; return 0;
}
