.text
.globl f
.type f,@function
f:
    addi sp, sp, -16
    sw a0, 0(sp)
    lw t0, 0(sp)
    addiw t0, t0, 0
    sw t0, 4(sp)
    li t0, 3
    li t1, 4
    mulw t0, t0, t1
    sw t0, 8(sp)
    lw t0, 4(sp)
    lw t1, 8(sp)
    addw a0, t0, t1
    addi sp, sp, 16
    ret
.size f, .-f
