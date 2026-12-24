# The rules of gui/build-window.sh, which sets OUT, C_SOURCES and EXAMPLES.
CC = gcc
CXX = g++
SDL_FLAGS := $(shell pkg-config --cflags sdl2)
C_FLAGS = -std=gnu23 -O1 -g -Wall -Wextra -Wno-unused-parameter -Werror \
	-Iinclude -Igui -DEXAMPLES_DIRECTORY='"$(EXAMPLES)"'
IMGUI_FLAGS = -std=c++20 -O2 -g -isystem deps/imgui $(SDL_FLAGS)
CXX_FLAGS = $(IMGUI_FLAGS) -Wall -Wextra -Wpedantic -Wconversion -Werror -Igui

IMGUI_SOURCES = $(wildcard deps/imgui/*.cpp)
OBJECTS = $(C_SOURCES:%.c=$(OUT)/%.o) $(OUT)/gui/imgui-wrapper.o \
	$(IMGUI_SOURCES:%.cpp=$(OUT)/%.o)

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
