#include <jni.h>
#include <dlfcn.h>

typedef unsigned long long u64;
typedef unsigned char u8;
static void *lib;

static void *sym(const char *name) {
  if (!lib) {
    lib = dlopen("libsodium.so", RTLD_NOW);
    if (!lib) return 0;
    int (*init)(void) = (int (*)(void))dlsym(lib, "sodium_init");
    if (!init || init() < 0) return 0;
  }
  return dlsym(lib, name);
}

JNIEXPORT jbyteArray JNICALL Java_com_smcp_smcp_Sodium_seal(JNIEnv *e, jclass k, jbyteArray m, jbyteArray pk) {
  int (*f)(u8 *, const u8 *, u64, const u8 *) = (int (*)(u8 *, const u8 *, u64, const u8 *))sym("crypto_box_seal");
  jsize n = (*e)->GetArrayLength(e, m);
  if (!f || (*e)->GetArrayLength(e, pk) != 32) return 0;
  jbyteArray out = (*e)->NewByteArray(e, n + 48);
  jbyte *mb = (*e)->GetByteArrayElements(e, m, 0), *pb = (*e)->GetByteArrayElements(e, pk, 0), *ob = (*e)->GetByteArrayElements(e, out, 0);
  int r = f((u8 *)ob, (u8 *)mb, n, (u8 *)pb);
  (*e)->ReleaseByteArrayElements(e, out, ob, 0);
  (*e)->ReleaseByteArrayElements(e, m, mb, JNI_ABORT);
  (*e)->ReleaseByteArrayElements(e, pk, pb, JNI_ABORT);
  return r ? 0 : out;
}

JNIEXPORT jbyteArray JNICALL Java_com_smcp_smcp_Sodium_open(JNIEnv *e, jclass k, jbyteArray c, jbyteArray nonce, jbyteArray key) {
  int (*f)(u8 *, u64 *, u8 *, const u8 *, u64, const u8 *, u64, const u8 *, const u8 *) =
      (int (*)(u8 *, u64 *, u8 *, const u8 *, u64, const u8 *, u64, const u8 *, const u8 *))sym("crypto_aead_xchacha20poly1305_ietf_decrypt");
  jsize n = (*e)->GetArrayLength(e, c);
  if (!f || n < 16 || (*e)->GetArrayLength(e, nonce) != 24 || (*e)->GetArrayLength(e, key) != 32) return 0;
  jbyteArray out = (*e)->NewByteArray(e, n - 16);
  jbyte *cb = (*e)->GetByteArrayElements(e, c, 0), *nb = (*e)->GetByteArrayElements(e, nonce, 0),
        *kb = (*e)->GetByteArrayElements(e, key, 0), *ob = (*e)->GetByteArrayElements(e, out, 0);
  u64 len = 0;
  int r = f((u8 *)ob, &len, 0, (u8 *)cb, n, 0, 0, (u8 *)nb, (u8 *)kb);
  (*e)->ReleaseByteArrayElements(e, out, ob, 0);
  (*e)->ReleaseByteArrayElements(e, c, cb, JNI_ABORT);
  (*e)->ReleaseByteArrayElements(e, nonce, nb, JNI_ABORT);
  (*e)->ReleaseByteArrayElements(e, key, kb, JNI_ABORT);
  return r ? 0 : out;
}
