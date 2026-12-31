declare module '*.mp3' {
  const url: string;
  export default url;
}

declare module '*.glb' {
  const bytes: Uint8Array<ArrayBuffer>;
  export default bytes;
}

declare module '*.html' {
  const markup: string;
  export default markup;
}
