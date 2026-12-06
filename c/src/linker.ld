OUTPUT_ARCH(riscv)
ENTRY( _start )

PHDRS
{
  text PT_LOAD FLAGS(5); /* R_X */
  data PT_LOAD FLAGS(6); /* RW_ */
}

SECTIONS
{
  . = 0x80000000;
  .text : {
    KEEP(*(.text.init))
    *(.text .text.*)
  }

     . = ALIGN(8);
    rodata_start = .;
    .rodata : {
        *(.rodata .rodata.*)
    }

    . = ALIGN(8);
    data_start = .;
    .data : {
        *(.data .data.*)
        *(.sdata .sdata.*)
    }

    . = ALIGN(8);
    PROVIDE(bss_start = .);
    .bss : {
        *(.bss .bss.*)
        *(.sbss .sbss.*)
    }
    . = ALIGN(8);
    PROVIDE(bss_end = .);

    . = ALIGN(8);
    __malloc_buffer = .;
}
