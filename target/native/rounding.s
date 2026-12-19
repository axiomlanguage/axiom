.section .rodata
.p2align 3
AxTexts:
    .quad 0
.text
.globl main
.data
.p2align 3
AxArguments:
    .quad 0, 0
AxInputError:
    .byte 65,120,105,111,109,32,99,111,117,108,100,32,110,111,116,32,111,112,101,110,32,111,114,32,114,101,97,100,32,116,104,101,32,105,110,112,117,116,46,10
AxReadOnly:
    .byte 114,0
AxDecimal:
    .byte 37,108,108,100,0
.text
.p2align 2
main:
    pushq %rbp
    movq %rsp, %rbp
    pushq %r15
    subq $8, %rsp
    movl %edi, %edi
    movq %rdi, AxArguments(%rip)
    movq %rsi, AxArguments+8(%rip)
    movl $512, %r15d
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    call AxFn302
    addq $16, %rsp
    subq $16, %rsp
    movq %rax, (%rsp)
    xorl %edi, %edi
    call fflush
    testl %eax, %eax
    jne AxTrap
    movq (%rsp), %rax
    addq $16, %rsp
    movq -8(%rbp), %r15
    leave
    ret
AxInputFailure:
    movl $2, %edi
    leaq AxInputError(%rip), %rsi
    movl $40, %edx
    call write
    movl $66, %edi
    call exit
    ud2
AxTrap:
    movl $70, %edi
    call exit
    ud2
AxFn370:
    pushq %rbp
    movq %rsp, %rbp
    decq %r15
    js AxTrap
    subq $304, %rsp
    movq 16(%rbp), %rax
    movq %rax, -8(%rbp)
    movq -8(%rbp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $63, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setg %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL1
    movabsq $64, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setge %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL4
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $64, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setle %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL4
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $8, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rcx, %rcx
    je AxTrap
    cmpq $-1, %rcx
    jne 1f
    movabsq $0x8000000000000000, %rdx
    cmpq %rdx, %rax
    je AxTrap
1:
    cqto
    idivq %rcx
    movq %rdx, %rax
    testq %rax, %rax
    jns 2f
    testq %rcx, %rcx
    js 1f
    addq %rcx, %rax
    jmp 2f
1:
    subq %rcx, %rax
2:
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    sete %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL4
    jmp AxL3
AxL4:
    jmp AxTrap
AxL3:
    movq (%rsp), %rax
    addq $16, %rsp
    incq %r15
    leave
    ret
    jmp AxL2
AxL1:
AxL2:
    movq -8(%rbp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $4, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    addq %rcx, %rax
    jo AxTrap
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $8, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rcx, %rcx
    je AxTrap
    cmpq $-1, %rcx
    jne 1f
    movabsq $0x8000000000000000, %rdx
    cmpq %rdx, %rax
    je AxTrap
1:
    cqto
    idivq %rcx
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $8, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    imulq %rcx, %rax
    jo AxTrap
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setge %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL6
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $64, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setle %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL6
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $8, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rcx, %rcx
    je AxTrap
    cmpq $-1, %rcx
    jne 1f
    movabsq $0x8000000000000000, %rdx
    cmpq %rdx, %rax
    je AxTrap
1:
    cqto
    idivq %rcx
    movq %rdx, %rax
    testq %rax, %rax
    jns 2f
    testq %rcx, %rcx
    js 1f
    addq %rcx, %rax
    jmp 2f
1:
    subq %rcx, %rax
2:
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    sete %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL6
    jmp AxL5
AxL6:
    jmp AxTrap
AxL5:
    movq (%rsp), %rax
    addq $16, %rsp
    incq %r15
    leave
    ret
    ud2
AxFn372:
    pushq %rbp
    movq %rsp, %rbp
    decq %r15
    js AxTrap
    subq $304, %rsp
    movq 16(%rbp), %rax
    movq %rax, -8(%rbp)
    movq -8(%rbp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $2, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rcx, %rcx
    je AxTrap
    cmpq $-1, %rcx
    jne 1f
    movabsq $0x8000000000000000, %rdx
    cmpq %rdx, %rax
    je AxTrap
1:
    cqto
    idivq %rcx
    movq %rdx, %rax
    testq %rax, %rax
    jns 2f
    testq %rcx, %rcx
    js 1f
    addq %rcx, %rax
    jmp 2f
1:
    subq %rcx, %rax
2:
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    sete %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL7
    movq -8(%rbp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $1, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    addq %rcx, %rax
    jo AxTrap
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setge %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL10
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $255, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setle %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL10
    jmp AxL9
AxL10:
    jmp AxTrap
AxL9:
    movq (%rsp), %rax
    addq $16, %rsp
    incq %r15
    leave
    ret
    jmp AxL8
AxL7:
AxL8:
    movq -8(%rbp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $1, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    subq %rcx, %rax
    jo AxTrap
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setge %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL12
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $255, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setle %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL12
    jmp AxL11
AxL12:
    jmp AxTrap
AxL11:
    movq (%rsp), %rax
    addq $16, %rsp
    incq %r15
    leave
    ret
    ud2
AxFn373:
    pushq %rbp
    movq %rsp, %rbp
    decq %r15
    js AxTrap
    subq $304, %rsp
    movq 16(%rbp), %rax
    movq %rax, -8(%rbp)
    movq -8(%rbp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    sete %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL14
    movabsq $25, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setge %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL16
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $255, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setle %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL16
    jmp AxL15
AxL16:
    jmp AxTrap
AxL15:
    call AxFn372
    addq $16, %rsp
    subq $16, %rsp
    movq %rax, (%rsp)
    call AxFn370
    addq $16, %rsp
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setge %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL18
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $255, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setle %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL18
    jmp AxL17
AxL18:
    jmp AxTrap
AxL17:
    movq (%rsp), %rax
    addq $16, %rsp
    incq %r15
    leave
    ret
    jmp AxL13
AxL14:
    movq -8(%rbp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $1, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    sete %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL19
    movabsq $25, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setge %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL21
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $255, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setle %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL21
    jmp AxL20
AxL21:
    jmp AxTrap
AxL20:
    call AxFn370
    addq $16, %rsp
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setge %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL23
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $255, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setle %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL23
    jmp AxL22
AxL23:
    jmp AxTrap
AxL22:
    call AxFn372
    addq $16, %rsp
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    incq %r15
    leave
    ret
    jmp AxL13
AxL19:
    jmp AxTrap
AxL13:
    ud2
AxFn302:
    pushq %rbp
    movq %rsp, %rbp
    decq %r15
    js AxTrap
    subq $304, %rsp
    movq 16(%rbp), %rax
    movq %rax, -8(%rbp)
    movabsq $16, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $18, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $25, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $59, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    movq %rax, -40(%rbp)
    movq (%rsp), %rax
    addq $16, %rsp
    movq %rax, -32(%rbp)
    movq (%rsp), %rax
    addq $16, %rsp
    movq %rax, -24(%rbp)
    movq (%rsp), %rax
    addq $16, %rsp
    movq %rax, -16(%rbp)
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    movq %rax, -56(%rbp)
AxL24:
    movq -56(%rbp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $4, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setl %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL25
    movq -56(%rbp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    sete %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL27
    addq $16, %rsp
    movq -16(%rbp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    jmp AxL26
AxL27:
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $1, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    sete %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL28
    addq $16, %rsp
    movq -24(%rbp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    jmp AxL26
AxL28:
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $2, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    sete %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL29
    addq $16, %rsp
    movq -32(%rbp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    jmp AxL26
AxL29:
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $3, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    sete %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL30
    addq $16, %rsp
    movq -40(%rbp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    jmp AxL26
AxL30:
    jmp AxTrap
AxL26:
    movq (%rsp), %rax
    addq $16, %rsp
    movq %rax, -48(%rbp)
    movq -48(%rbp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setge %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL32
    movq (%rsp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $255, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq %rcx, %rax
    setle %al
    movzbq %al, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    testq %rax, %rax
    je AxL32
    jmp AxL31
AxL32:
    jmp AxTrap
AxL31:
    call AxFn370
    addq $16, %rsp
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    movq %rax, %rsi
    leaq AxDecimal(%rip), %rdi
    xorl %eax, %eax
    call printf
    testl %eax, %eax
    js AxTrap
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    addq $16, %rsp
    movabsq $32, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq $256, %rax
    jae AxTrap
    movl %eax, %edi
    call putchar
    testl %eax, %eax
    js AxTrap
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    addq $16, %rsp
    movq -56(%rbp), %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movabsq $1, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rcx
    addq $16, %rsp
    movq (%rsp), %rax
    addq $16, %rsp
    addq %rcx, %rax
    jo AxTrap
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    movq %rax, -56(%rbp)
    jmp AxL24
AxL25:
    movabsq $10, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq $256, %rax
    jae AxTrap
    movl %eax, %edi
    call putchar
    testl %eax, %eax
    js AxTrap
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    addq $16, %rsp
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    call AxFn373
    addq $16, %rsp
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    movq %rax, %rsi
    leaq AxDecimal(%rip), %rdi
    xorl %eax, %eax
    call printf
    testl %eax, %eax
    js AxTrap
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    addq $16, %rsp
    movabsq $32, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq $256, %rax
    jae AxTrap
    movl %eax, %edi
    call putchar
    testl %eax, %eax
    js AxTrap
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    addq $16, %rsp
    movabsq $1, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    call AxFn373
    addq $16, %rsp
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    movq %rax, %rsi
    leaq AxDecimal(%rip), %rdi
    xorl %eax, %eax
    call printf
    testl %eax, %eax
    js AxTrap
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    addq $16, %rsp
    movabsq $10, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    cmpq $256, %rax
    jae AxTrap
    movl %eax, %edi
    call putchar
    testl %eax, %eax
    js AxTrap
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    addq $16, %rsp
    movabsq $0, %rax
    subq $16, %rsp
    movq %rax, (%rsp)
    movq (%rsp), %rax
    addq $16, %rsp
    incq %r15
    leave
    ret
    ud2
.section .note.GNU-stack,"",%progbits
