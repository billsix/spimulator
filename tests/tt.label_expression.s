# A data expression's label is patched in when the label is defined, so it
# can only be added: two labels, a subtracted label and a scaled label are
# each an assembly error (exit 2), not a wrong word.  Each line below is one.
	.data
first:	.word	1, 2, 3, 4
second:	.word	5
	.word	second - first
	.word	16 - first
	.word	2 * first
	.text
	.globl main
main:
	jr $ra
