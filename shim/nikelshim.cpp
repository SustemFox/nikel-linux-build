// Compatibility shim for Android 7.1 (SDK 25) MTK/Mali vendor blobs running on
// the Android 9 Halium GSI. Provides symbols that Android 9 removed:
//  - android_atomic_* (dropped from libcutils in O)   <- libvcodecdrv.so
//  - eglQueryStringImplementationANDROID (C++ mangled) <- libgem.so
//  - android::hardware::details::gBnMap            <- 8.1 vendor android.hidl.base@1.0.so
// Loaded by adding DT_NEEDED libnikelshim.so to the blobs that need it.
#include <stdint.h>
#include <dlfcn.h>

extern "C" {
int32_t android_atomic_acquire_load(volatile const int32_t* a) { return __atomic_load_n(a, __ATOMIC_ACQUIRE); }
int32_t android_atomic_release_load(volatile const int32_t* a) { __atomic_thread_fence(__ATOMIC_SEQ_CST); return __atomic_load_n(a, __ATOMIC_RELAXED); }
void android_atomic_acquire_store(int32_t v, volatile int32_t* a) { __atomic_store_n(a, v, __ATOMIC_RELAXED); __atomic_thread_fence(__ATOMIC_SEQ_CST); }
void android_atomic_release_store(int32_t v, volatile int32_t* a) { __atomic_store_n(a, v, __ATOMIC_RELEASE); }
int32_t android_atomic_inc(volatile int32_t* a) { return __atomic_fetch_add(a, 1, __ATOMIC_SEQ_CST); }
int32_t android_atomic_dec(volatile int32_t* a) { return __atomic_fetch_sub(a, 1, __ATOMIC_SEQ_CST); }
int32_t android_atomic_add(int32_t v, volatile int32_t* a) { return __atomic_fetch_add(a, v, __ATOMIC_SEQ_CST); }
int32_t android_atomic_and(int32_t v, volatile int32_t* a) { return __atomic_fetch_and(a, v, __ATOMIC_SEQ_CST); }
int32_t android_atomic_or(int32_t v, volatile int32_t* a) { return __atomic_fetch_or(a, v, __ATOMIC_SEQ_CST); }
// returns 0 on success, like libcutils
int android_atomic_acquire_cas(int32_t o, int32_t n, volatile int32_t* a) { return !__atomic_compare_exchange_n(a, &o, n, false, __ATOMIC_ACQUIRE, __ATOMIC_ACQUIRE); }
int android_atomic_release_cas(int32_t o, int32_t n, volatile int32_t* a) { return !__atomic_compare_exchange_n(a, &o, n, false, __ATOMIC_RELEASE, __ATOMIC_RELAXED); }
int android_atomic_cas(int32_t o, int32_t n, volatile int32_t* a) { return !__atomic_compare_exchange_n(a, &o, n, false, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST); }
}

typedef const char* (*qs_t)(void*, int);
// Android 7 libEGL exported this C++ symbol; forward to eglQueryString.
__attribute__((visibility("default")))
const char* eglQueryStringImplementationANDROID(void* dpy, int name) {
    static qs_t real = (qs_t)dlsym(RTLD_DEFAULT, "eglQueryString");
    return real ? real(dpy, name) : nullptr;
}

// Android 8.1 vendor android.hidl.base@1.0.so references
// android::hardware::details::gBnMap (ConcurrentMap<const IBase*, wp<BHwBinder>>),
// which Android 9 libhidltransport no longer exports to vendor (vndk-sp-26).
// Layout: libc++ std::map (begin_node, end_node.left, size) + std::mutex
// (bionic pthread_mutex_t, 40 bytes on arm64). An empty libc++ map has
// begin_node == &end_node. Never destroyed on purpose.
namespace android { namespace hardware { namespace details {
struct NikelBnMap {
    void* begin_node;
    void* end_left;
    unsigned long size;
    alignas(8) unsigned char mutex[40];
    NikelBnMap() : begin_node(&end_left), end_left(nullptr), size(0), mutex{} {}
};
__attribute__((visibility("default"))) NikelBnMap gBnMap;
}}}
