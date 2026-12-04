# Every AST node carries its own line, also when the scanner has already
# read the newline that ends the statement: syscall (no operands) and addi
# (an expression last) are lines 6 and 7, not 7 and 8.
	.text
main:
	syscall
	addi $a0, $0, 0
	jr $ra
