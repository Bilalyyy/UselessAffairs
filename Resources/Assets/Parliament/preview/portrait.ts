import {
  HalfFloatType,
  Matrix4,
  ShaderMaterial,
  WebGLRenderTarget,
  type PerspectiveCamera,
  type Scene,
  type WebGLRenderer,
} from 'three';
import { FullScreenQuad } from 'three/addons/postprocessing/Pass.js';
import { stations } from '../stage';

// The empty aisle between the lectern and the public benches allows two
// depth ranges. Blur the distant gallery once per framing, keeping the
// foreground and the moving edges of the doors at full resolution.
export function portraitRenderer(renderer: WebGLRenderer, scene: Scene) {
  const backdrop = new WebGLRenderTarget(320, 180, {
    type: renderer.extensions.has('EXT_color_buffer_float') ? HalfFloatType : undefined,
  });
  const blurred = backdrop.clone();
  blurred.depthBuffer = false;
  const material = new ShaderMaterial({
    uniforms: { gallery: { value: backdrop.texture } },
    depthTest: false,
    depthWrite: false,
    vertexShader: `
      varying vec2 coords;
      void main(){ coords=uv; gl_Position=vec4(position.xy,0.,1.); }`,
    fragmentShader: `
      uniform sampler2D gallery;
      varying vec2 coords;
      void main(){
        vec2 texel=1./vec2(textureSize(gallery,0));
        vec3 sum=vec3(0.);
        float weight=0.;
        for(int y=-2;y<=2;y++)for(int x=-2;x<=2;x++){
          vec2 offset=vec2(x,y);
          float k=exp(-dot(offset,offset)*.36);
          sum+=texture2D(gallery,coords+offset*texel).rgb*k;
          weight+=k;
        }
        gl_FragColor=vec4(sum/weight,1.);
      }`,
  });
  const quad = new FullScreenQuad(material);
  const lastView = new Matrix4(),
    view = new Matrix4();
  renderer.domElement.addEventListener('webglcontextrestored', () => lastView.identity());
  return (camera: PerspectiveCamera) => {
    camera.updateMatrixWorld();
    const distance = stations.minister.origin[2] - camera.position.z;
    if (
      camera.fov > 44 ||
      distance < 2 ||
      distance > 5.01 ||
      Math.abs(camera.position.x) > 0.01 ||
      camera.matrixWorld.elements[10] > -0.96
    ) {
      renderer.render(scene, camera);
      return;
    }
    const { near, far } = camera;
    const background = scene.background;
    const split = distance + 1;
    view.multiplyMatrices(camera.projectionMatrix, camera.matrixWorldInverse);
    const target = renderer.getRenderTarget();
    try {
      if (!lastView.equals(view)) {
        camera.near = split;
        camera.updateProjectionMatrix();
        const width = Math.max(
          1,
          Math.min(renderer.capabilities.maxTextureSize, Math.round(180 * camera.aspect)),
        );
        backdrop.setSize(width, 180);
        blurred.setSize(width, 180);
        renderer.setRenderTarget(backdrop);
        renderer.render(scene, camera);
        renderer.setRenderTarget(blurred);
        quad.render(renderer);
        renderer.setRenderTarget(target);
        lastView.copy(view);
      }
      scene.background = blurred.texture;
      camera.near = near;
      camera.far = split;
      camera.updateProjectionMatrix();
      renderer.render(scene, camera);
    } finally {
      renderer.setRenderTarget(target);
      scene.background = background;
      camera.near = near;
      camera.far = far;
      camera.updateProjectionMatrix();
    }
  };
}
