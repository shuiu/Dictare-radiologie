registerProcessor('captare', class extends AudioWorkletProcessor {
  constructor() { super(); this.b = new Float32Array(4800); this.n = 0; this.port.onmessage = () => { this.port.postMessage(this.b.slice(0, this.n)); this.n = 0; this.port.postMessage('end'); }; }
  process(i) {
    const x = i[0][0];
    if (x) for (let k = 0; k < x.length; k++) { this.b[this.n++] = x[k]; if (this.n === this.b.length) { this.port.postMessage(this.b.slice()); this.n = 0; } }
    return true;
  }
});
