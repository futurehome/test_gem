interface VX_tlb_flush_if ();
    logic req;
    logic done;
    modport master (
        output req,
        input  done
    );
    modport slave (
        input  req,
        output done
    );
endinterface
