# The rules of gui/web/build.sh, which sets OUT, C_SOURCES and FILES.  They make
#   $(OUT)/page/index.html   the teaching mode, for a browser
#   $(OUT)/session.js        its session, for the test under Node
C_FLAGS = -std=gnu23 -O2 -Wall -Wextra -Wno-unused-parameter -Werror \
	-Iinclude -isystem include/compat -Igui -DEXAMPLES_DIRECTORY='"/examples/src"' \
	-DPROGRAMS_DIRECTORY='"/programs"'
# SDL2 is Emscripten's own.  Its OpenGL is OpenGL ES 3, which browsers call WebGL 2.
WINDOW_FLAGS = -std=c++20 -O2 -isystem deps/imgui -sUSE_SDL=2 -DIMGUI_IMPL_OPENGL_ES3
CXX_FLAGS = $(WINDOW_FLAGS) -Wall -Wextra -Wpedantic -Wconversion -Werror -Igui
# run_error leaves the engine with longjmp.
JUMP_FLAGS = -sSUPPORT_LONGJMP=emscripten
LINK_FLAGS = -O2 $(JUMP_FLAGS) -sALLOW_MEMORY_GROWTH=1 -sSTACK_SIZE=1MB

IMGUI_SOURCES = $(wildcard deps/imgui/*.cpp)
ENGINE_OBJECTS = $(C_SOURCES:%.c=$(OUT)/%.o)
WINDOW_OBJECTS = $(OUT)/gui/window.o $(OUT)/gui/imgui-wrapper.o \
	$(IMGUI_SOURCES:%.cpp=$(OUT)/%.o)
OBJECTS = $(ENGINE_OBJECTS) $(WINDOW_OBJECTS) $(OUT)/gui/session-program.o

all: $(OUT)/page/index.html $(OUT)/session.js

$(OUT)/page/index.html: $(ENGINE_OBJECTS) $(WINDOW_OBJECTS) gui/web/page.html \
		gui/web/page.js $(OUT)/spimcc.js $(FILES)
	@mkdir -p $(@D)
	em++ $(LINK_FLAGS) -sUSE_SDL=2 -sMIN_WEBGL_VERSION=2 -sMAX_WEBGL_VERSION=2 \
		-sENVIRONMENT=web --shell-file gui/web/page.html --preload-file $(OUT)/files@/ \
		-lidbfs.js --pre-js gui/web/page.js --extern-pre-js $(OUT)/spimcc.js \
		-o $@ $(ENGINE_OBJECTS) $(WINDOW_OBJECTS)

$(OUT)/session.js: $(ENGINE_OBJECTS) $(OUT)/gui/session-program.o gui/web/session-node.js \
		$(OUT)/spimcc.js
	emcc $(LINK_FLAGS) -sENVIRONMENT=node -sEXIT_RUNTIME=1 -lnodefs.js \
		--pre-js gui/web/session-node.js --extern-pre-js $(OUT)/spimcc.js -o $@.new \
		$(ENGINE_OBJECTS) $(OUT)/gui/session-program.o
	(echo '#!/usr/bin/env node'; cat $@.new) > $@
	chmod +x $@

# The students' compiler.  It is JavaScript, not WebAssembly, because a page may not start
# a WebAssembly program at once, only later.  createSpimcc() makes a fresh copy.
SPIMCC_SOURCES = examples/src/lang/spimcc/spimcc.c examples/src/print-string.c \
	examples/src/print-char.c examples/src/read-char.c examples/src/lib/libstr/libstr.c
$(OUT)/spimcc.js: $(SPIMCC_SOURCES) examples/src/io.h gui/web/spimcc-os.h gui/web/spimcc-os.js
	@mkdir -p $(@D)
	emcc -std=gnu23 -O2 -Iexamples/src -include gui/web/spimcc-os.h -D_start=spimcc_main \
		--js-library gui/web/spimcc-os.js -sWASM=0 -sWASM_ASYNC_COMPILATION=0 -sMODULARIZE \
		-sEXPORT_NAME=createSpimcc -sFILESYSTEM=0 -sENVIRONMENT=web,node --no-entry \
		-sINCOMING_MODULE_JS_API=[] -sEXPORTED_FUNCTIONS=_spimcc_main -o $@ $(SPIMCC_SOURCES)

$(OUT)/%.o: %.c
	@mkdir -p $(@D)
	emcc $(C_FLAGS) $(JUMP_FLAGS) -MMD -c -o $@ $<

$(OUT)/gui/%.o: gui/%.cpp
	@mkdir -p $(@D)
	em++ $(CXX_FLAGS) -MMD -c -o $@ $<

$(OUT)/deps/%.o: deps/%.cpp
	@mkdir -p $(@D)
	em++ $(WINDOW_FLAGS) -MMD -c -o $@ $<

-include $(OBJECTS:.o=.d)
