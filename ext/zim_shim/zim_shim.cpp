// Minimal C interface to libzim's writer (libzim itself is C++ only, so Ruby FFI cannot call it).
// Used by ZimExport::FfiWriter. Every function returning int returns 0 on success and -1 on failure,
// in which case zim_shim_error() describes the last error raised on this thread.
#include <zim/writer/contentProvider.h>
#include <zim/writer/creator.h>
#include <zim/writer/item.h>

#include <exception>
#include <string>

using zim::writer::Creator;

namespace {
thread_local std::string last_error;

template <typename F>
int guarded(F&& body) {
  try {
    body();
    return 0;
  } catch (const std::exception& e) {
    last_error = e.what();
  } catch (...) {
    last_error = "unknown libzim error";
  }
  return -1;
}
}  // namespace

extern "C" {

const char* zim_shim_error() { return last_error.c_str(); }

// Returns NULL on failure.
void* zim_shim_open(const char* path, const char* language, const char* main_path, unsigned workers) {
  Creator* creator = nullptr;
  int status = guarded([&] {
    creator = new Creator();
    creator->configIndexing(true, language).configNbWorkers(workers);
    creator->setMainPath(main_path);
    creator->startZimCreation(path);
  });
  if (status == 0) return creator;
  delete creator;
  return nullptr;
}

int zim_shim_add_metadata(void* creator, const char* name, const char* value) {
  return guarded([&] { static_cast<Creator*>(creator)->addMetadata(name, value); });
}

int zim_shim_add_illustration(void* creator, const char* png, size_t size) {
  return guarded([&] { static_cast<Creator*>(creator)->addIllustration(48, std::string(png, size)); });
}

// front_article: whether the reader app should offer the entry in title search
int zim_shim_add_item(void* creator, const char* path, const char* mimetype, const char* title,
                      const char* content, size_t size, int front_article) {
  return guarded([&] {
    zim::writer::Hints hints{{zim::writer::FRONT_ARTICLE, front_article ? 1u : 0u}};
    static_cast<Creator*>(creator)->addItem(
        zim::writer::StringItem::create(path, mimetype, title, hints, std::string(content, size)));
  });
}

int zim_shim_finish(void* creator) {
  return guarded([&] { static_cast<Creator*>(creator)->finishZimCreation(); });
}

void zim_shim_free(void* creator) { delete static_cast<Creator*>(creator); }

}  // extern "C"
