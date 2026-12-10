# Each AST node carries its own line, even after the scanner read the ending
# newline (syscall, addi: lines 6 and 7, not 7 and 8), and its own columns:
# on line 9 the label and the instruction after it get separate ranges.
	.text
main:
	syscall
	addi $a0, $0, 0
	jr $ra
done: jr $ra
