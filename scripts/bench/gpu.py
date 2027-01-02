"""Small Linux EGL/OpenGL binding for offscreen measurements. No window or game."""
import ctypes as c
from functools import lru_cache

I, U, P, F, S = c.c_int, c.c_uint, c.c_void_p, c.c_float, c.c_char_p
egl = c.CDLL("libEGL.so.1")
lib = c.CDLL("libGL.so.1")


def bind(dll, name, result, *args):
    fn = getattr(dll, name)
    fn.restype = result
    fn.argtypes = args
    return fn


def context(software):
    # Enumerate physical EGL devices, avoiding DISPLAY and the desktop session.
    proc = bind(egl, "eglGetProcAddress", P, S)
    query = proc(b"eglQueryDevicesEXT")
    platform = proc(b"eglGetPlatformDisplayEXT")
    if not query or not platform:
        raise RuntimeError("EGL_EXT_platform_device required")
    devices, count = (P * 32)(), I()
    c.CFUNCTYPE(I, I, P, P)(query)(32, devices, c.byref(count))
    get_display = c.CFUNCTYPE(P, U, P, P)(platform)
    for device in devices[:count.value]:
        display = P(get_display(0x313F, device, None))
        if not egl.eglInitialize(display, None, None):
            continue
        egl.eglBindAPI(0x30A2)
        attrs = (I * 7)(0x3098, 4, 0x30FB, 4, 0x30FD, 1, 0x3038)
        create = bind(egl, "eglCreateContext", P, P, P, P, P)
        ctx = P(create(display, None, None, attrs))
        if ctx and egl.eglMakeCurrent(display, None, None, ctx):
            string = bind(lib, "glGetString", S, U)
            renderer = string(0x1F01).decode()
            cpu = any(x in renderer.lower() for x in ("llvmpipe", "softpipe", "swrast", "software"))
            bits = I()
            lib.glGetQueryiv(0x88BF, 0x8864, c.byref(bits))
            if cpu == software and bits.value:
                return dict(renderer=renderer, version=string(0x1F02).decode(),
                            timer_bits=bits.value, software=cpu)
            egl.eglMakeCurrent(display, None, None, None)
        egl.eglTerminate(display)
    raise RuntimeError("No matching OpenGL 4.4 EGL device with timer queries. "
                       "Use --software only for functional checks.")


# Signatures for the subset used here. Object names and enums fit in 32 bits.
@lru_cache(None)
def api(name, args="", result=None):
    types = dict(i=I, u=U, p=P, f=F, s=S, z=c.c_ssize_t, b=c.c_ubyte)
    return bind(lib, "gl" + name, result, *(types[t] for t in args))


def check(where):
    err = lib.glGetError()
    if err:
        raise RuntimeError(f"{where}: GL error 0x{err:x}")


def gen(kind):
    value = U()
    getattr(lib, "glGen" + kind)(1, c.byref(value))
    return value.value


def delete(kind, objects):
    if objects:
        getattr(lib, "glDelete" + kind)(len(objects), (U * len(objects))(*objects))


ATTRS = [("vaPosition", 3), ("vaNormal", 3), ("vaColor", 4), ("vaUV0", 2),
         ("mc_Entity", 4), ("mc_midTexCoord", 2), ("at_midBlock", 4), ("vaUV2", 2)]


def compile_program(name, sources):
    program = lib.glCreateProgram()
    for stage, source in sources:
        shader = lib.glCreateShader(stage)
        code = S(source.encode())
        api("ShaderSource", "iipp")(shader, 1, c.byref(code), None)
        lib.glCompileShader(shader)
        status(shader, "Shader", 0x8B81, name)
        lib.glAttachShader(program, shader)
        lib.glDeleteShader(shader)
    for i, (attr, _) in enumerate(ATTRS):
        api("BindAttribLocation", "iis")(program, i, attr.encode())
    lib.glLinkProgram(program)
    status(program, "Program", 0x8B82, name)
    return program


def status(obj, kind, param, label):
    ok = I()
    getattr(lib, "glGet" + kind + "iv")(obj, param, c.byref(ok))
    if not ok.value:
        log = c.create_string_buffer(16384)
        getattr(lib, "glGet" + kind + "InfoLog")(obj, len(log), None, log)
        raise RuntimeError(f"{label}: {log.value.decode()}")


@lru_cache(None)
def location(program, key):
    return api("GetUniformLocation", "is", I)(program, key.encode())


_uniforms = {}


def uniform(program, key, value):
    # Uniform state is local to the linked program and survives glUseProgram.
    if _uniforms.get((program,key)) == value:
        return
    _uniforms[program,key] = value
    loc = location(program, key)
    if loc < 0:
        return
    if isinstance(value, int):
        lib.glUniform1i(loc, value)
    elif isinstance(value, float):
        api("Uniform1f", "if")(loc, value)
    elif len(value) in (9, 16):
        matrix = "UniformMatrix4fv" if len(value) == 16 else "UniformMatrix3fv"
        api(matrix, "iibp")(loc, 1, 0, (F * len(value))(*value))
    elif len(value) == 2:
        lib.glUniform2i(loc, *value)
    else:
        api("Uniform3f", "ifff")(loc, *value)


def mesh(vertices):
    """Indexed quads preserve the pack's gl_VertexID % 4 convention."""
    vao, vbo, ibo = gen("VertexArrays"), gen("Buffers"), gen("Buffers")
    lib.glBindVertexArray(vao)
    stride = 4 * sum(n for _, n in ATTRS)
    count = len(vertices) // stride
    indices = (U * (count // 4 * 6))(*(i + j for i in range(0, count, 4)
                                       for j in (0, 1, 2, 0, 2, 3)))
    for target, buf, data, size in ((0x8892, vbo, bytes(vertices), len(vertices)),
                                    (0x8893, ibo, indices, c.sizeof(indices))):
        lib.glBindBuffer(target, buf)
        api("BufferData", "izpi")(target, size, data, 0x88E4)
    offset = 0
    for i, (name, n) in enumerate(ATTRS):
        lib.glEnableVertexAttribArray(i)
        if name == "vaUV2":
            api("VertexAttribIPointer", "iiiip")(i, n, 0x1404, stride, offset)
        else:
            api("VertexAttribPointer", "iiibip")(i, n, 0x1406, 0, stride, offset)
        offset += 4 * n
    return vao, (vbo, ibo), len(indices)


# internal, transfer format, transfer type
FORMATS = dict(rgba=(0x8058, 0x1908, 0x1401), hdr=(0x8C3A, 0x1907, 0x1406),
               half=(0x881A, 0x1908, 0x1406), noise=(0x8814, 0x1908, 0x1406),
               depth=(0x8CAC, 0x1902, 0x1406), uint=(0x8236, 0x8D94, 0x1405),
               uvec2=(0x823C, 0x8228, 0x1405))


class Texture:
    def __init__(self, fmt, size, data=None, linear=False, compare=False):
        self.size = size
        self.id = gen("Textures")
        self.target = t = 0x806F if len(size) == 3 else 0x0DE1
        self.format, self.pixel, self.typ = FORMATS[fmt]
        lib.glBindTexture(t, self.id)
        api(f"TexStorage{len(size)}D", "iii" + "i"*len(size))(t, 1, self.format, *size)
        for param in (0x2800, 0x2801):
            lib.glTexParameteri(t, param, 0x2601 if linear else 0x2600)
        if data is None:
            for param in (0x2802, 0x2803, 0x8072):
                lib.glTexParameteri(t, param, 0x812F)
            self.clear()
        else:
            api("TexSubImage2D", "iiiiiiiip")(t, 0, 0, 0, *size, self.pixel, self.typ, data)
        if compare:
            lib.glTexParameteri(t, 0x884C, 0x884E)
        check(f"texture {size} {fmt}")

    def clear(self):
        value = c.byref(F(1)) if self.pixel == 0x1902 else None
        api("ClearTexImage", "iiiip")(self.id, 0, self.pixel, self.typ, value)

    def bind_image(self, unit):
        lib.glBindImageTexture(unit, self.id, 0, int(len(self.size) == 3), 0, 0x88BA, self.format)

    def copy_to(self, other):
        lib.glCopyImageSubData(self.id, self.target, 0, 0, 0, 0,
                               other.id, other.target, 0, 0, 0, 0, *self.size, 1)

    def pixels(self):
        w, h = self.size
        data = c.create_string_buffer(w*h*4)
        lib.glBindTexture(self.target, self.id)
        api("GetTexImage", "iiiip")(self.target, 0, 0x1908, 0x1401, data)
        check("readback")
        return data.raw


def framebuffer(colors, depth=None):
    fbo = gen("Framebuffers")
    lib.glBindFramebuffer(0x8D40, fbo)
    attachments = [0x8CE0+i for i in range(len(colors))]
    for point, tex in zip(attachments, colors):
        lib.glFramebufferTexture(0x8D40, point, tex.id, 0)
    if depth:
        lib.glFramebufferTexture(0x8D40, 0x8D00, depth.id, 0)
    lib.glDrawBuffers(len(colors), (U * len(colors))(*attachments))
    if not colors:
        lib.glReadBuffer(0)
    if lib.glCheckFramebufferStatus(0x8D40) != 0x8CD5:
        raise RuntimeError("Incomplete benchmark framebuffer")
    return fbo


class Timers:
    """Collect a whole batch before reading any queries, avoiding per-pass stalls."""
    def __init__(self):
        self.pending = []

    def measure(self, key, fn, *args):
        query = gen("Queries")
        lib.glBeginQuery(0x88BF, query)
        fn(*args)
        lib.glEndQuery(0x88BF)
        self.pending.append((key, query))

    def resolve(self):
        value = c.c_uint64()
        result = {}
        for key, query in self.pending:
            lib.glGetQueryObjectui64v(query, 0x8866, c.byref(value))
            result[key] = value.value / 1e6
        delete("Queries", [q for _, q in self.pending])
        self.pending.clear()
        check("timer queries")
        return result
