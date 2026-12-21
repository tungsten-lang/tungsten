# Run inside the target Linux container with the portable inputs.
# Static raylib and Basis. Link platform graphics through the system driver.
RAY := $(CURDIR)/raylib
FLAGS := -O3 -DNDEBUG -fPIC -fvisibility=hidden -ffunction-sections -fdata-sections
CODEC := $(FLAGS) -std=c++17 -fno-strict-aliasing -Ibasis-src
PROGRAMS := tidelight solid_camera stillwater gamepad skylark resident_maps shader_stages pattern loom
.DELETE_ON_ERROR:
all: $(PROGRAMS)
$(RAY)/lib/libraylib.a: 6.2.tar.gz
	sha256sum -c native/raylib.sha256
	tar -xzf $<
	cmake -S raylib-6.2 -B gl -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
	  -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_INSTALL_PREFIX=$(RAY) \
	  -DBUILD_EXAMPLES=OFF -DGLFW_BUILD_WAYLAND=OFF -DGLFW_BUILD_X11=ON
	cmake --build gl --parallel 2
	cmake --install gl
device.o: native/device.c $(wildcard native/*.h runtime/*.h) $(RAY)/lib/libraylib.a
	$(CC) $(FLAGS) -std=gnu11 -Iruntime -I$(RAY)/include -c $< -o $@
zstd.o: basis-src/zstd/zstddeclib.c
	$(CC) $(FLAGS) -c $< -o $@
basis.o: basis-src/transcoder/basisu_transcoder.cpp native/basis.sha256
	$(CXX) $(CODEC) -c $< -o $@
codec.o: native/texture_codec.cpp native/basis.sha256
	$(CXX) $(CODEC) -c $< -o $@
$(PROGRAMS): %: %.o device.o runtime.o zstd.o codec.o basis.o $(RAY)/lib/libraylib.a
	$(CXX) -pie -Wl,--gc-sections,-z,relro,-z,now -o $@ $^ -lX11 -lGL -lm -lpthread -ldl
