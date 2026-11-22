#include "Vrom_probe.h"
#include "verilated.h"
#include <cstdio>
static Vrom_probe* d;
int main(int argc,char**argv){ Verilated::commandArgs(argc,argv); d=new Vrom_probe;
 for (int a : {0,1,16}) { d->addr=a; d->eval(); printf("addr %d: %08x %08x %08x %08x\n", a, d->data[0], d->data[1], d->data[2], d->data[3]); }
 d->final(); delete d; return 0; }
