(async () => {

const { mat3, mat4, vec3 } = glMatrix
const stats = new Stats();

const canvas = document.querySelector('canvas')
const gl = canvas.getContext('webgl2')

const loadText = async path => await fetch(path).then(r => r.text())
const loadBuffer = async path => await fetch(path).then(r => r.arrayBuffer())
const loadImage = path => new Promise(resolve => {
  const img = new Image()
  img.src = path
  img.onload = () => resolve(img)
})

class GLProgram {

  static compileShader(type, source) {
    const shader = gl.createShader(type)

    gl.shaderSource(shader, source)
    gl.compileShader(shader)

    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) {
      throw `failed to compile shader: ${gl.getShaderInfoLog(shader)}`
    }

    return shader
  }

  constructor(shaderSources) {
    this.program = gl.createProgram()

    for (const [type, source] of shaderSources) {
      const shader = GLProgram.compileShader(type, source)
      gl.attachShader(this.program, shader)
    }

    gl.linkProgram(this.program);

    if (!gl.getProgramParameter(this.program, gl.LINK_STATUS)) {
      throw `failed to link program: ${gl.getProgramInfoLog(this.program)}`
    }
  }

  use() { gl.useProgram(this.program) }
  u(name) { return gl.getUniformLocation(this.program, name) }
  a(name) { return gl.getAttribLocation(this.program, name) }
}
const toRadians = deg => deg / 180 * Math.PI
class Camera {

  position = vec3.fromValues(0, 0, 0)
  angleY = 0
  angleX = 0

  up = vec3.fromValues(0, 1, 0)

  fov = 90
  near = 1
  far = 10000

  proj() {
    return mat4.perspective(mat4.create(), toRadians(this.fov), W / H, this.near, this.far)
  }

  view() {
    return mat4.lookAt(mat4.create(), this.position, vec3.add(vec3.create(), this.position, this.forward()), this.up)
  }

  forward() {
    const yawRad = toRadians(this.angleX)
    const pitchRad = toRadians(this.angleY)
    
    return vec3.fromValues(
      Math.cos(pitchRad) * Math.sin(yawRad),
      Math.sin(pitchRad),
      Math.cos(pitchRad) * Math.cos(yawRad)
    )
  }

  right() {
    return vec3.negate(vec3.create(), vec3.normalize(vec3.create(), vec3.cross(vec3.create(), this.forward(), this.up)))
  }
}

class GLTexture {
  filtering = true
  repeat = true

  constructor(target, width, height, depth = 1, channels = 1, floats = false) {
    this.target = target
    this.tex = gl.createTexture()
    this.width = width
    this.height = height
    this.depth = depth
    this.channels = channels

    if (floats) {
      const floatLinearExt = gl.getExtension('OES_texture_float_linear');
      if (!floatLinearExt) {
        console.warn('OES_texture_float_linear not supported - float textures will use NEAREST filtering');
        this.filtering = false;
      }
    }

    gl.bindTexture(this.target, this.tex)
    if (this.target == gl.TEXTURE_3D) {
      gl.texImage3D(
        target, 0,
        channels <= 1 ? gl.R8 : (floats ? gl.RGBA32F : gl.RGBA),
        width, height, depth, 0,
        channels <= 1 ? gl.RED : gl.RGBA,
        floats ? gl.FLOAT : gl.UNSIGNED_BYTE,
        null
      )
    } else {
      gl.texImage2D(
        target, 0,
        channels <= 1 ? gl.R8 : (floats ? gl.RGBA32F : gl.RGBA),
        width, height, 0,
        channels <= 1 ? gl.RED : gl.RGBA,
        floats ? gl.FLOAT : gl.UNSIGNED_BYTE,
        null
      )
    }
    this.settings()
  }

  settings() {
    gl.texParameteri(this.target, gl.TEXTURE_MIN_FILTER, this.filtering ? gl.LINEAR : gl.NEAREST)
    gl.texParameteri(this.target, gl.TEXTURE_MAG_FILTER, this.filtering ? gl.LINEAR : gl.NEAREST)
    gl.texParameteri(this.target, gl.TEXTURE_WRAP_S, this.repeat ? gl.REPEAT : gl.CLAMP_TO_EDGE)
    gl.texParameteri(this.target, gl.TEXTURE_WRAP_T, this.repeat ? gl.REPEAT : gl.CLAMP_TO_EDGE)
    gl.texParameteri(this.target, gl.TEXTURE_WRAP_R, this.repeat ? gl.REPEAT : gl.CLAMP_TO_EDGE)
  }

  static from3DImage(img, side = 8, channels = 1) {
    const tex = new GLTexture(gl.TEXTURE_3D, img.width / side, img.height / side, side * side, channels)
    const imgCanvas = document.createElement('canvas')
    const ctx = imgCanvas.getContext('2d')
    imgCanvas.width  = 64
    imgCanvas.height = 64
    gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1)
    for (let z = 0; z < 64; ++z) {
      const x = ~~(z % 8)
      const y = 7 - ~~(z / 8)
      ctx.drawImage(img, x * 64, y * 64, 64, 64, 0, 0, 64, 64)
      gl.texSubImage3D(tex.target, 0, 0, 0, z, 64, 64, 1, gl.RED, gl.UNSIGNED_BYTE, imgCanvas)
    }
    imgCanvas.remove()
    return tex
  }

  static from3DBuffer(buffer) {
    const tex = new GLTexture(gl.TEXTURE_3D, 64, 64, 64, 4, true)

    gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1)
    const frame = new Float32Array(64 * 64 * 4)
    for (let z = 0; z < 64; ++z) {
      const X = ~~(z % 8)
      const Y = 7 - ~~(z / 8)

      for (let x = 0; x < 64; ++x)
      for (let y = 0; y < 64; ++y)
      for (let i = 0; i < 4; ++i) {
        const _x = x + X * 64
        const _y = y + Y * 64
        frame[(x + 64 * y) * 4 + i] = buffer[(_x + 512 * _y) * 4 + i]  
      }
      gl.texSubImage3D(tex.target, 0, 0, 0, z, 64, 64, 1, gl.RGBA, gl.FLOAT, frame)
    }

    return tex
  }
}

const PARAMS = {
  resolutionScale: 0.5,
  boxSize: { x: 5000, y: 5000, z: 5000 },

  sun: {
    sun_light_angle: 80,
    sun_light_direction: { x: 0.0, y: 0.8, z: 0.2 },
    sun_light_energy: 12,
    sun_light_color: { r: 255, g: 207, b: 141 }
  },

  skybox: {
    rayleigh: 2.0,
    rayleigh_color: { r: 76, g: 103, b: 153 },
    mie: 0.005,
    mie_eccentricity: 0.8,
    mie_color: { r: 175, g: 185, b: 207 },

    turbidity: 10.0,
    sun_disk_scale: 1.0,
    ground_color: { r: 25.5, g: 17.85, b: 8.67 },
    
    exposure: 1.0
  },

  clouds: {
    wind_vector: { x: 2.0, y: 0.0, z: -3.0 },
    wind_uplift: 3.0,

    base_height: 0.0,
    base_scale: 1000.0,
    base_squeeze: 0.5,

    detail_scale: 420.0,
    detail_amount: 0.5,
    detail_dist: 10.0,

    volume_scale: 150.0,
    volume_density_low: 4.0,
    volume_density_high: 10.0,

    render_normal_offset: 7.0,
    render_normal_blur: 7.0,
    render_ao_amount: 2.0,
    render_hg_base: 0.7,
    render_hg_amount: 0.5,
    render_hg_mask: 0.05,
    render_hg_color_saturation: 1.0,
    render_hg_color_power: 0.2,
    render_sky_color_saturation: 1.0,

    render_direct_shadow_ramp_dist: 1000.0,
    render_direct_shadow_jitter: 0.05,
    render_short_shadow_amount: 0.1,
    render_short_shadow_dist: 70.0,

    render_smooth_shadow_offset: 150.0,
    render_smooth_shadow_bias: 100.0,
    render_smooth_shadow_amount: 1.0
  },

  fogNear: 800,
  fogFar: 1400
}

const skyboxBufferProgram = new GLProgram([
  [ gl.VERTEX_SHADER,   await loadText('./skybox_buffer_vert.glsl') ],
  [ gl.FRAGMENT_SHADER, await loadText('./skybox_buffer_frag.glsl') ]
])
const skyboxBlitProgram = new GLProgram([
  [ gl.VERTEX_SHADER,   await loadText('./vert.glsl') ],
  [ gl.FRAGMENT_SHADER, await loadText('./skybox_blit_frag.glsl') ]
])
const cloudProgram = new GLProgram([
  [ gl.VERTEX_SHADER,   await loadText('./vert.glsl') ],
  [ gl.FRAGMENT_SHADER, await loadText('./frag.glsl') ]
])

const skyboxTexture = new GLTexture(gl.TEXTURE_2D, 512, 512, 1, 3, false)
const skyboxFramebuffer = gl.createFramebuffer()
gl.bindFramebuffer(gl.FRAMEBUFFER, skyboxFramebuffer)
gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, skyboxTexture.tex, 0)
gl.bindFramebuffer(gl.FRAMEBUFFER, null)

const cloudVolumeTexture  = GLTexture.from3DImage(await loadImage('./textures/cloud_volume.png'))
const cloudSDFBaseTexture = GLTexture.from3DBuffer(new Float32Array(await loadBuffer('./textures/cloud_sdf_base.floats')))
const cloudSDFDetailTexture = GLTexture.from3DBuffer(new Float32Array(await loadBuffer('./textures/cloud_sdf_detail_b.floats')))

let W, H
function onResize() {
  canvas.width  = W = window.innerWidth * window.devicePixelRatio * PARAMS.resolutionScale
  canvas.height = H = window.innerHeight * window.devicePixelRatio * PARAMS.resolutionScale
}
window.addEventListener('resize', onResize)
onResize()

const camera = new Camera()
camera.position[0] = -400
camera.position[1] = 50
camera.position[2] = -400
camera.angleY = -20
camera.angleX = 45

const keyboard = {}
let mouseDeltaX = 0, mouseDeltaY = 0
window.addEventListener('keydown', e => keyboard[e.code] = true)
window.addEventListener('keyup', e => keyboard[e.code] = false)
const isPressed = code => keyboard[code] ?? false

const onMouseMove = e => {
  const deltaX = e.movementX || e.mozMovementX || 0;
  const deltaY = e.movementY || e.mozMovementY || 0;
  
  mouseDeltaX += deltaX
  mouseDeltaY += deltaY
}
canvas.addEventListener('click', () => {
  canvas.requestPointerLock()
})
document.addEventListener('pointerlockchange', () => {
  if (document.pointerLockElement === canvas) {
    document.addEventListener('mousemove', onMouseMove);
  } else {
    document.removeEventListener('mousemove', onMouseMove);
  }
})

function uniforms(program, obj) {
  for (const key in obj) {
    const v = obj[key]
    if (typeof v === 'number') {
      gl.uniform1f(program.u(key), v)
    } else if (v.x !== undefined) {
      gl.uniform3f(program.u(key), v.x, v.y, v.z)
    } else if (v.r !== undefined) {
      gl.uniform3f(program.u(key), v.r / 255, v.g / 255, v.b / 255)
    }
  }
}

const FACE_LEFT  = 0
const FACE_RIGHT = 1
const FACE_DOWN  = 2
const FACE_UP    = 3
const FACE_BACK  = 4
const FACE_FRONT = 5

let time = 0.0
let lastTime = Date.now()
function render() {
  stats.begin();

  const now = Date.now()
  const deltaTimeMs = now - lastTime
  const deltaTime = deltaTimeMs / 1000
  lastTime = now

  gl.viewport(0, 0, W, H)
  gl.clearColor(0, 0, 0, 1)
  gl.clear(gl.DEPTH_BUFFER_BIT | gl.COLOR_BUFFER_BIT)
  
  time += deltaTime

  fps.innerText = Math.round(1000 / deltaTimeMs) + ''
  resolution.innerText = `${canvas.width}x${canvas.height}`

  // gl.enable(gl.DEPTH_TEST)
  gl.enable(gl.BLEND)
  gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA)

  // wireframe
  const ext = gl.getExtension('WEBGL_polygon_mode');
  if (ext) {
    ext.polygonModeWEBGL(gl.FRONT_AND_BACK, false ? ext.LINE_WEBGL : ext.FILL_WEBGL);
  }

  const sensitivity = 0.33
  camera.angleX -= mouseDeltaX * sensitivity
  camera.angleY -= mouseDeltaY * sensitivity 
  camera.angleY = Math.max(-89, Math.min(89, camera.angleY))
  mouseDeltaX = 0
  mouseDeltaY = 0

  const speed = isPressed('ShiftLeft') || isPressed('ShiftRight') ? 200 : 50
  vec3.add(camera.position, camera.position, vec3.scale(vec3.create(), camera.forward(), speed * (isPressed('KeyW') - isPressed('KeyS')) * deltaTime))
  vec3.add(camera.position, camera.position, vec3.scale(vec3.create(), camera.right(),   speed * (isPressed('KeyA') - isPressed('KeyD')) * deltaTime))

  const proj = camera.proj()
  const view = camera.view()

  with (skyboxBufferProgram) {
    gl.bindFramebuffer(gl.FRAMEBUFFER, skyboxFramebuffer)

    gl.viewport(0, 0, 512, 512)

    use()
    gl.uniformMatrix4fv(u('u_proj'), false, proj)
    gl.uniformMatrix4fv(u('u_view'), false, view)
    gl.uniform3fv(u('u_camera'), camera.position)
    gl.uniform1f(u('u_time'), time)
    uniforms(skyboxBufferProgram, PARAMS.sun)
    uniforms(skyboxBufferProgram, PARAMS.skybox)
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4)

    gl.bindFramebuffer(gl.FRAMEBUFFER, null)
  }

  gl.viewport(0, 0, W, H)

  with (skyboxBlitProgram) {
    use()

    gl.uniformMatrix4fv(u('u_proj'), false, proj)
    gl.uniformMatrix4fv(u('u_view'), false, view)
    gl.uniform3fv(u('u_camera'), camera.position)
    gl.uniform1f(u('u_time'), time)
    gl.uniform3f(u('u_size'), 5000.0, 5000.0, 5000.0)

    gl.activeTexture(gl.TEXTURE1)
    gl.bindTexture(gl.TEXTURE_3D, cloudSDFBaseTexture.tex)
    gl.uniform1i(u('cloud_base_texture'), 1)

    gl.activeTexture(gl.TEXTURE3)
    gl.bindTexture(gl.TEXTURE_2D, skyboxTexture.tex)
    gl.uniform1i(u('u_skybox_tex'), 3)

    for (let face = 0; face < 6; ++face) {
      gl.uniform1i(u('u_face'), face)
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4)
    }
  }

  with (cloudProgram) {
    use()

    gl.uniformMatrix4fv(u('u_proj'), false, proj)
    gl.uniformMatrix4fv(u('u_view'), false, view)
    gl.uniform3fv(u('u_camera'), camera.position)
    gl.uniform1f(u('u_time'), time)
    gl.uniform3f(u('u_size'), PARAMS.boxSize.x, PARAMS.boxSize.y, PARAMS.boxSize.z)
    gl.uniform2f(u('u_resolution'), W, H)

    uniforms(cloudProgram, PARAMS.sun)
    uniforms(cloudProgram, PARAMS.clouds)

    gl.uniform2f(u('u_fog_distance'), PARAMS.fogNear, PARAMS.fogFar)

    gl.activeTexture(gl.TEXTURE0)
    gl.bindTexture(gl.TEXTURE_3D, cloudVolumeTexture.tex)
    gl.uniform1i(u('volume_texture'), 0)

    gl.activeTexture(gl.TEXTURE1)
    gl.bindTexture(gl.TEXTURE_3D, cloudSDFBaseTexture.tex)
    gl.uniform1i(u('base_texture'), 1)

    gl.activeTexture(gl.TEXTURE2)
    gl.bindTexture(gl.TEXTURE_3D, cloudSDFDetailTexture.tex)
    gl.uniform1i(u('detail_texture'), 2)

    gl.activeTexture(gl.TEXTURE3)
    gl.bindTexture(gl.TEXTURE_2D, skyboxTexture.tex)
    gl.uniform1i(u('buffer_sky'), 3)

    const rX = PARAMS.boxSize.x / 2
    const rY = PARAMS.boxSize.y / 2
    const rZ = PARAMS.boxSize.z / 2
    const [x, y, z] = camera.position

    const faces = []
    if (x < rX && x > -rX && y < rY && y > -rY && z < rZ && z > -rZ) {
      faces.push(0, 1, 2, 3, 4, 5)
    } else {
      if (x >= -rX) faces.push(FACE_LEFT)
      if (x <=  rX) faces.push(FACE_RIGHT)
      if (y <= -rY) faces.push(FACE_DOWN)
      if (y >=  rY) faces.push(FACE_UP)
      if (z <= -rZ) faces.push(FACE_BACK)
      if (z >=  rZ) faces.push(FACE_FRONT)
    }
    for (const face of faces) {
      gl.uniform1i(u('u_face'), face)
      gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, 1)
    }
  }

  stats.end();
  requestAnimationFrame(render)
}
render()

const gui = new dat.GUI()
gui.domElement.remove()
document.querySelector('#tools').appendChild(gui.domElement)

stats.showPanel( 0 );
var perfLi = document.createElement("li");
perfLi.style.height = '50px'
stats.domElement.style.position = "static";
perfLi.appendChild(stats.domElement);
perfLi.classList.add("gui-stats");
gui.__ul.appendChild(perfLi)

gui.add(PARAMS, 'resolutionScale', 0.125, 1).step(0.125).onChange(onResize)

with (gui.addFolder('size')) {
  add(PARAMS.boxSize, 'x', 0.1, 1000)
  add(PARAMS.boxSize, 'y', 0.1, 100)
  add(PARAMS.boxSize, 'z', 0.1, 1000)
}

function uniformsFolder(name) {
  with (gui.addFolder(name)) {
    for (const key in PARAMS[name]) {
      const v = PARAMS[name][key]
      if (typeof v === 'number') {
        if (key.endsWith('_angle')) {
          const box = add(PARAMS[name], key, -180, 180)
          box.onChange(() => {
            const angle = PARAMS[name][key]
            PARAMS[name][`${key.substring(0, key.length - 6)}_direction`] = {
              x: 0,
              y: Math.cos(angle / 180 * Math.PI),
              z: Math.sin(angle / 180 * Math.PI)
            }
          })
        } else {
          add(PARAMS[name], key)
        }
      } else if (v.x !== undefined) {
        const f = addFolder(key)
        f.add(PARAMS[name][key], 'x')
        f.add(PARAMS[name][key], 'y')
        f.add(PARAMS[name][key], 'z')
      } else if (v.r !== undefined) {
        addColor(PARAMS[name], key)
      }
    }
  }
}

uniformsFolder('sun')
uniformsFolder('skybox')
uniformsFolder('clouds')

// gui.add(PARAMS, 'fogNear')
// gui.add(PARAMS, 'fogFar')

})();