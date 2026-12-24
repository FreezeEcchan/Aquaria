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

# Paksa resolusi game mengikuti ukuran layar HP
python3 - <<'PY'
import re
from pathlib import Path

f = Path("BBGE/Core.cpp")
t = f.read_text(encoding="latin-1")

def patch(text, pattern, make):
    m = re.search(pattern, text)
    if not m:
        return text, False
    return text[:m.end()] + make(m.group(1), m.group(2)) + text[m.end():], True

t, ok1 = patch(t, r'bool\s+Core::initGraphicsLibrary\s*\(\s*int\s+(\w+)\s*,\s*int\s+(\w+)[^)]*\)\s*\{', lambda w, h: f'''
#ifdef __ANDROID__
    {{
        SDL_InitSubSystem(SDL_INIT_VIDEO);
        SDL_DisplayMode m;
        if (SDL_GetCurrentDisplayMode(0, &m) == 0 && m.w > 0 && m.h > 0)
        {{
            {w} = m.w > m.h ? m.w : m.h;
            {h} = m.w > m.h ? m.h : m.w;
        }}
        SDL_Log("AQSIZE %dx%d", (int){w}, (int){h});
    }}
#endif
''')

t, ok2 = patch(t, r'void\s+Core::enable2DWide\s*\(\s*int\s+(\w+)\s*,\s*int\s+(\w+)\s*\)\s*\{', lambda w, h: f'''
#ifdef __ANDROID__
    {w} = width;
    {h} = height;
#endif
''')

print("initGraphicsLibrary:", ok1, "enable2DWide:", ok2)
if not ok1:
    raise SystemExit("ERROR: initGraphicsLibrary tidak ditemukan")
f.write_text(t, encoding="latin-1")
PY

# Matikan frame buffer (efek layar) di Android
python3 - <<'PY'
import re
from pathlib import Path

f = Path("BBGE/FrameBuffer.cpp")
t = f.read_text(encoding="latin-1")
m = re.search(r'bool\s+FrameBuffer::init\s*\([^)]*\)\s*\{', t)
if not m:
    raise SystemExit("ERROR: FrameBuffer::init tidak ditemukan")
add = '\n#ifdef __ANDROID__\n    return false;\n#endif\n'
f.write_text(t[:m.end()] + add + t[m.end():], encoding="latin-1")
print("FrameBuffer dimatikan untuk Android")
PY

# Tahan ketukan singkat supaya terbaca sebagai klik
python3 - <<'PY'
from pathlib import Path
h = '''#include <SDL.h>
static Uint32 aqDownAt = 0;
static int SDLCALL aqWatch(void *, SDL_Event *e)
{
    if (e->type == SDL_MOUSEBUTTONDOWN && e->button.button == SDL_BUTTON_LEFT)
    {
        aqDownAt = SDL_GetTicks() | 1;
        SDL_Log("AQTAP %d,%d", e->button.x, e->button.y);
    }
    return 0;
}
static Uint32 AQ_GetMouseState(int *x, int *y)
{
    static bool added = false;
    if (!added)
    {
        added = true;
        SDL_AddEventWatch(aqWatch, 0);
    }
    Uint32 s = SDL_GetMouseState(x, y);
    if (aqDownAt)
    {
        Uint32 t = SDL_GetTicks() - aqDownAt;
        if (t < 80)
            s &= ~SDL_BUTTON_LMASK;
        else if (t < 250)
            s |= SDL_BUTTON_LMASK;
    }
    return s;
}
'''
n = 0
for d in ("BBGE", "Aquaria"):
    for f in Path(d).rglob("*.cpp"):
        t = f.read_text(encoding="latin-1")
        if "SDL_GetMouseState(" in t:
            f.write_text(h + t.replace("SDL_GetMouseState(", "AQ_GetMouseState("), encoding="latin-1")
            print("ketukan dipasang di", f)
            n += 1
if n == 0:
    raise SystemExit("ERROR: SDL_GetMouseState tidak ditemukan")
PY
