# Builds the C interface used by ZimExport::FfiWriter. Needs a C++17 compiler and libzim-dev.
CXXFLAGS ?= -O2 -Wall -Wextra

libzim_shim.so: zim_shim.cpp
	$(CXX) -std=c++17 -fPIC -shared $(CXXFLAGS) $(CPPFLAGS) $< -o $@ $(LDFLAGS) -lzim

clean:
	rm -f libzim_shim.so

.PHONY: clean
