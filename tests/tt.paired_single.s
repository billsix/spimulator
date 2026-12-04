# Paired-single (.ps) instructions are not supported: spim cannot run them,
# so assembling this file must reject the line, not assemble it to a word
# the engine cannot execute.
	.text
	.globl main
main:
	add.ps $f0, $f2, $f4
	jr $ra
