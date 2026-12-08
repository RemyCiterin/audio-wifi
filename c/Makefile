all: compile objdump hex

compiler_rt:
	echo 'comptime { _ = @import("std"); }' > build/dummy.zig
	zig build-lib build/dummy.zig \
	  -target riscv32-freestanding \
	  -mcpu=generic_rv32+m \
	  -fcompiler-rt \
		-femit-bin=build/libcompiler_rt.a \
	  -OReleaseSmall


compile: compiler_rt
	# No cache to fix issues with ".incbin src/test.lua"
	zig cc --target=riscv32-freestanding-none -mcpu=generic_rv32+m \
		-ffreestanding -nostdlib src/*.c src/init.S -Tsrc/linker.ld \
		-o build/main -fno-sanitize=undefined -I src \
		-Wimplicit-function-declaration ./build/libcompiler_rt.a \
		-ggdb --no-warnings -Wa -MD -Os

qemu:
	qemu-system-riscv32 \
  	-M virt -serial stdio -display \
  	none -m 1024M -bios none \
  	-kernel build/main \
  	-cpu rv32,pmp=false -smp 1

qemu_gdb:
	qemu-system-riscv32 \
  	-machine virt \
  	-bios none \
  	-nographic \
  	-kernel build/main \
		-smp 1 \
		-m 1G -s -S

hex:
	@./elf_to_hex/elf_to_hex_32 build/main ../Mem.hex

objdump:
	@echo "Objdump"
	riscv32-none-elf-objdump -d build/main > build/firmware.asm

clean:
	@echo "Clean"
	@rm -f ./build/*
