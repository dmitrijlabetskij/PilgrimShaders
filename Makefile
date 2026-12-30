# Инструменты и каталоги сборки PilgrimShaders (Iris + Vulkan-ready core)
PYTHON = python3
GLSLANG = glslangValidator
GLSLC := $(shell command -v glslc 2>/dev/null)

SRC_DIR = shaders/src
OUT_DIR = shaders/compiled
DIST_DIR = dist
PACK_ZIP = $(DIST_DIR)/PilgrimShaders.zip

# Поиск опциональных Vulkan/Aperture .vert, .frag, .comp исходников в shaders/src
VERT_SOURCES = $(wildcard $(SRC_DIR)/*.vert)
FRAG_SOURCES = $(wildcard $(SRC_DIR)/*.frag)
COMP_SOURCES = $(wildcard $(SRC_DIR)/*.comp)
OBJECTS = $(patsubst $(SRC_DIR)/%, $(OUT_DIR)/%.spv, $(VERT_SOURCES) $(FRAG_SOURCES) $(COMP_SOURCES))

all: validate spirv

# Проверка всех Iris GLSL-шейдеров и компиляция ядра /lib/*.glsl в Vulkan SPIR-V
validate:
	$(PYTHON) -B scripts/validate_shaders.py

# Опциональная компиляция будущих Vulkan/Aperture шейдеров из shaders/src -> .spv
spirv: $(OUT_DIR) $(OBJECTS)

$(OUT_DIR):
	mkdir -p $(OUT_DIR)

$(OUT_DIR)/%.spv: $(SRC_DIR)/%
ifdef GLSLC
	$(GLSLC) $< -o $@
else
	$(GLSLANG) -V $< -o $@
endif

# Упаковка готового шейдерпака для Minecraft (Iris)
pack: validate
	mkdir -p $(DIST_DIR)
	rm -f $(PACK_ZIP)
	zip -r $(PACK_ZIP) shaders -x "shaders/src/*" "shaders/compiled/*"

clean:
	rm -rf $(OUT_DIR) $(PACK_ZIP)

.PHONY: all validate spirv pack clean

.PHONY: benchmark benchmark-list
benchmark:
	$(PYTHON) -B scripts/benchmark.py $(BENCH_ARGS)

benchmark-list:
	$(PYTHON) -B scripts/benchmark.py --list

.PHONY: benchmark-test
benchmark-test:
	$(PYTHON) -B scripts/test_benchmark.py
