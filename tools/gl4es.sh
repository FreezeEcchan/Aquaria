#!/usr/bin/env bash
# Pasang gl4es (penerjemah OpenGL PC ke OpenGL ES) untuk build Android
set -e
CMAKE_BIN="$ANDROID_HOME/cmake/3.22.1/bin/cmake"

git clone --depth 1 --branch v1.1.6 https://github.com/ptitSeb/gl4es.git /tmp/gl4es
"$CMAKE_BIN" -S /tmp/gl4es -B /tmp/gl4es-build -G Ninja \
  -DCMAKE_MAKE_PROGRAM="$ANDROID_HOME/cmake/3.22.1/bin/ninja" \
  -DCMAKE_TOOLCHAIN_FILE="$NDK_HOME/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-24 \
  -DCMAKE_BUILD_TYPE=Release \
  -DNOX11=ON -DNOEGL=ON -DSTATICLIB=ON -DDEFAULT_ES=2 \
  -DCMAKE_C_FLAGS="-DNO_INIT_CONSTRUCTOR"
"$CMAKE_BIN" --build /tmp/gl4es-build

export GL4ES_LIB="$(find /tmp/gl4es /tmp/gl4es-build -name libGL.a | head -n 1)"
test -n "$GL4ES_LIB" || { echo "ERROR: libGL.a tidak ditemukan"; exit 1; }
NDK_BIN="$NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin"
"$NDK_BIN/llvm-nm" --defined-only --extern-only "$GL4ES_LIB" | awk 'NF==3 && $3 ~ /^gl[A-Z]/ {print $3, "gl4esx_" $3}' | sort -u > /tmp/rename.txt
"$NDK_BIN/llvm-objcopy" --redefine-syms=/tmp/rename.txt "$GL4ES_LIB"
python3 - <<'PY'
import os
from pathlib import Path

helper = r'''#ifdef __ANDROID__
#include <stdlib.h>
#include <SDL.h>
extern "C" {
    void set_getprocaddress(void *(*)(const char *));
    void set_getmainfbsize(void (*)(int *, int *));
    void initialize_gl4es(void);
    void *gl4es_GetProcAddress(const char *);
}
static void aq_fbsize(int *w, int *h)
{
    SDL_GL_GetDrawableSize(SDL_GL_GetCurrentWindow(), w, h);
}
static void *AQ_GL_PROC(const char *name)
{
    static bool ready = false;
    if (!ready)
    {
        ready = true;
        setenv("LIBGL_ES", "2", 1);
        setenv("LIBGL_NOTEST", "1", 1);
        set_getprocaddress(SDL_GL_GetProcAddress);
        set_getmainfbsize(aq_fbsize);
        initialize_gl4es();
    }
    return gl4es_GetProcAddress(name);
}
#else
#define AQ_GL_PROC SDL_GL_GetProcAddress
#endif
'''

count = 0
for folder in ("BBGE", "Aquaria"):
    for f in Path(folder).rglob("*.cpp"):
        text = f.read_text(encoding="latin-1")
        if "SDL_GL_GetProcAddress" not in text:
            continue
        text = text.replace("SDL_GL_GetProcAddress", "AQ_GL_PROC")
        f.write_text(helper + text, encoding="latin-1")
        print("gl4es dipasang di", f)
        count += 1

if count == 0:
    raise SystemExit("ERROR: SDL_GL_GetProcAddress tidak ditemukan")

with open("CMakeLists.txt", "a") as c:
    c.write('\nset(CMAKE_CXX_STANDARD_LIBRARIES "${CMAKE_CXX_STANDARD_LIBRARIES} '
            + os.environ["GL4ES_LIB"] + ' -llog -ldl -lm")\n')
PY
find . -name lgc.c -exec sed -i 's/strchr(svalue(mode)/__builtin_strchr(svalue(mode)/g' {} +
python3 - <<'PY'
from pathlib import Path
h = '''#include <SDL.h>
extern "C" void *gl4es_GetProcAddress(const char *);
static void AQ_SWAP(SDL_Window *w)
{
    ((void (*)(void))gl4es_GetProcAddress("glFlush"))();
    SDL_GL_SwapWindow(w);
}
'''
n = 0
for d in ("BBGE", "Aquaria"):
    for f in Path(d).rglob("*.cpp"):
        t = f.read_text(encoding="latin-1")
        if "SDL_GL_SwapWindow(" in t:
            f.write_text(h + t.replace("SDL_GL_SwapWindow(", "AQ_SWAP("), encoding="latin-1")
            n += 1
if n == 0:
    raise SystemExit("ERROR: SDL_GL_SwapWindow tidak ditemukan")
PY
python3 - <<'PY'
from pathlib import Path
diag = r'''    static int n = 0;
    if (n++ % 120 == 0)
    {
        typedef void (*R)(int,int,int,int,unsigned,unsigned,void*);
        typedef void (*I)(unsigned,int*);
        typedef unsigned (*E)(void);
        typedef const unsigned char *(*S)(unsigned);
        int W = 0, H = 0, vp[4] = {0,0,0,0};
        unsigned char px[4] = {0,0,0,0};
        SDL_GL_GetDrawableSize(w, &W, &H);
        ((I)gl4es_GetProcAddress("glGetIntegerv"))(0x0BA2, vp);
        ((R)gl4es_GetProcAddress("glReadPixels"))(W/2, H/2, 1, 1, 0x1908, 0x1401, px);
        const unsigned char *r = ((S)gl4es_GetProcAddress("glGetString"))(0x1F01);
        SDL_Log("AQDIAG frame=%d size=%dx%d vp=%d,%d,%d,%d pixel=%d,%d,%d err=0x%x gpu=%s",
                n, W, H, vp[0], vp[1], vp[2], vp[3], px[0], px[1], px[2],
                ((E)gl4es_GetProcAddress("glGetError"))(), r ? (const char*)r : "?");
    }
'''
key = "static void AQ_SWAP(SDL_Window *w)\n{\n"
found = 0
for d in ("BBGE", "Aquaria"):
    for f in Path(d).rglob("*.cpp"):
        t = f.read_text(encoding="latin-1")
        if key in t:
            f.write_text(t.replace(key, key + diag), encoding="latin-1")
            found += 1
if found == 0:
    raise SystemExit("ERROR: AQ_SWAP tidak ditemukan")
PY
python3 - <<'PY'
from pathlib import Path
test = r'''    {
        static int k = 0;
        typedef void (*R)(int,int,int,int,unsigned,unsigned,void*);
        typedef void (*F)(float,float,float,float);
        typedef void (*B)(int,int,int,int);
        typedef void (*U)(unsigned);
        typedef void (*GF)(unsigned,float*);
        typedef void (*GI)(unsigned,int*);
        typedef unsigned char (*IE)(unsigned);
        int W = 0, H = 0;
        SDL_GL_GetDrawableSize(w, &W, &H);
        if (k++ % 300 == 0)
        {
            unsigned char *p = (unsigned char*)SDL_calloc(W * H, 4);
            if (p)
            {
                ((R)gl4es_GetProcAddress("glReadPixels"))(0, 0, W, H, 0x1908, 0x1401, p);
                int lit = 0, mx = 0, my = 0;
                for (int y = 0; y < H; y++)
                    for (int x = 0; x < W; x++)
                    {
                        unsigned char *c = p + (y * W + x) * 4;
                        if (c[0] > 8 || c[1] > 8 || c[2] > 8)
                        {
                            lit++;
                            if (x > mx) mx = x;
                            if (y > my) my = y;
                        }
                    }
                SDL_Log("AQDIAG2 lit=%d max=%d,%d", lit, mx, my);
                SDL_free(p);
            }
        }
        float col[4];
        int box[4];
        ((GF)gl4es_GetProcAddress("glGetFloatv"))(0x0C22, col);
        ((GI)gl4es_GetProcAddress("glGetIntegerv"))(0x0C10, box);
        bool on = ((IE)gl4es_GetProcAddress("glIsEnabled"))(0x0C11);
        ((U)gl4es_GetProcAddress("glEnable"))(0x0C11);
        ((B)gl4es_GetProcAddress("glScissor"))(0, 0, 150, 150);
        ((F)gl4es_GetProcAddress("glClearColor"))(1, 0, 0, 1);
        ((U)gl4es_GetProcAddress("glClear"))(0x4000);
        ((F)gl4es_GetProcAddress("glClearColor"))(col[0], col[1], col[2], col[3]);
        ((B)gl4es_GetProcAddress("glScissor"))(box[0], box[1], box[2], box[3]);
        if (!on) ((U)gl4es_GetProcAddress("glDisable"))(0x0C11);
    }
'''
key = "static void AQ_SWAP(SDL_Window *w)\n{\n"
for d in ("BBGE", "Aquaria"):
    for f in Path(d).rglob("*.cpp"):
        t = f.read_text(encoding="latin-1")
        if key in t:
            f.write_text(t.replace(key, key + test), encoding="latin-1")
PY