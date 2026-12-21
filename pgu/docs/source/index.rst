.. Programming From The Ground Up documentation master file, created by
   sphinx-quickstart on Sat Aug 30 18:04:15 2025.

Programming From The Ground Up
==============================

| by Jonathan Bartlett
| Edited by Dominick Bruno, Jr.
| Ported to MIPS and spimulator by William Emerison Six

| Copyright © 2004 by Jonathan Bartlett
| Copyright © 2026 by William Emerison Six (MIPS/spimulator port)

Permission is granted to copy, distribute and/or modify this document
under the terms of the GNU Free Documentation License, Version 1.1 or any
later version published by the Free Software Foundation; with no Invariant
Sections, with no Front-Cover Texts, and with no Back-Cover Texts. A copy
of the license is included in :ref:`fdl`. In addition, you are granted
full rights to use the code examples for any purpose without even having
to credit the authors.

All trademarks are property of their respective owners.

This book is not a reference book, it is an introductory book. It is
therefore not suitable by itself to learn how to professionally program
in MIPS assembly language, as some details have been left out to make the
learning process smoother. The point of the book is to help the student
understand how assembly language and computer programming works, not to
be a reference to the subject. Reference information about a particular
processor can be obtained by contacting the company which makes it.

This edition rewrites the book's x86 examples and the prose that explains
them for MIPS running on spimulator; :ref:`historyap` records the port.
The original edition is at http://savannah.nongnu.org/projects/pgubook/

.. The notices above are upstream's <bookinfo> (upstreamSource/
   ProgrammingGroundUp.xml), with the port's copyright line second, as
   decided for the port (tasks/archive/2026/06/14/port-pgu-worklog.md,
   UPDATE 5).  "x86" became "MIPS" in the reference-book notice, as the port
   teaches MIPS.  The print edition's ISBN, publisher and purchase notices
   are left out.

.. The chapters and appendices follow upstream's order
   (upstreamSource/ProgrammingGroundUp.xml), less the GUI appendix the port
   dropped (guiap.rst) and with the port's worked-examples appendix after
   the GDB one.  The appendices are a toctree of their own in HTML; the PDF
   takes them from latex_appendices in conf.py.  cch.rst (a draft chapter
   the upstream book never includes) and guidelines.rst (an empty upstream
   stub) are not in the book.

.. toctree::
   :maxdepth: 2
   :numbered:
   :caption: Contents:

   intro.rst
   memory.rst
   firstprog.rst
   functions.rst
   files.rst
   records.rst
   robust.rst
   linking.rst
   memoryint.rst
   counting.rst
   otherlang.rst
   optimization.rst
   wherenext.rst

.. only:: html

   .. toctree::
      :maxdepth: 2
      :caption: Appendices:

      instructionsap.rst
      syscallap.rst
      asciiap.rst
      ctranslationap.rst
      gdbap.rst
      examplesap.rst
      historyap.rst
      fdlap.rst
      dedicationap.rst
