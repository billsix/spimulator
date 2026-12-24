# The rules of gui/build-window.sh, which sets OUT, C_SOURCES, EXAMPLES and
# PROGRAMS.
CC = gcc
CXX = g++
SDL_FLAGS := $(shell pkg-config --cflags sdl2)
C_FLAGS = -std=gnu23 -O1 -g -Wall -Wextra -Wno-unused-parameter -Werror \
	-Iinclude -Igui -DEXAMPLES_DIRECTORY='"$(EXAMPLES)"' \
	-DSPIMCC_PROGRAM='"$(abspath $(OUT))/spimcc"' \
	-DPROGRAMS_DIRECTORY='"$(PROGRAMS)"'
IMGUI_FLAGS = -std=c++20 -O2 -g -isystem deps/imgui $(SDL_FLAGS)
CXX_FLAGS = $(IMGUI_FLAGS) -Wall -Wextra -Wpedantic -Wconversion -Werror -Igui

IMGUI_SOURCES = $(wildcard deps/imgui/*.cpp)
OBJECTS = $(C_SOURCES:%.c=$(OUT)/%.o) $(OUT)/gui/imgui-wrapper.o \
	$(IMGUI_SOURCES:%.cpp=$(OUT)/%.o)

all: $(OUT)/spimulator-c-gui $(OUT)/spimcc

# The students' compiler, built as the comment at its top says.
SPIMCC_SOURCES = examples/src/lang/spimcc/spimcc.c examples/src/print-string.c \
	examples/src/print-char.c examples/src/read-char.c examples/src/lib/libstr/libstr.c
$(OUT)/spimcc: $(SPIMCC_SOURCES) examples/src/os.h examples/src/io.h
	@mkdir -p $(@D)
	$(CC) -g -std=gnu23 -nostdlib -Iexamples/src -o $@ $(SPIMCC_SOURCES)

$(OUT)/spimulator-c-gui: $(OBJECTS)
	$(CXX) -o $@ $^ $(shell pkg-config --libs sdl2) -lGL -lm

$(OUT)/%.o: %.c
	@mkdir -p $(@D)
	$(CC) $(C_FLAGS) -MMD -c -o $@ $<

$(OUT)/gui/%.o: gui/%.cpp
	@mkdir -p $(@D)
	$(CXX) $(CXX_FLAGS) -MMD -c -o $@ $<

$(OUT)/deps/%.o: deps/%.cpp
	@mkdir -p $(@D)
	$(CXX) $(IMGUI_FLAGS) -MMD -c -o $@ $<

-include $(OBJECTS:.o=.d)
