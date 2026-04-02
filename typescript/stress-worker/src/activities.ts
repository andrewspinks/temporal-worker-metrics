import type { StressConfig } from './config';

export async function greet(name: string): Promise<string> {
  return `Hello, ${name}!`;
}

export async function stressActivity(stressConfig: StressConfig): Promise<string> {
  if (stressConfig.type === 'cpu') {
    const end = Date.now() + stressConfig.durationMs;
    let result = 0;
    while (Date.now() < end) {
      // Tight math loop to consume CPU
      for (let i = 0; i < 1_000_000; i++) {
        result += Math.sqrt(i) * Math.sin(i);
      }
    }
    return `CPU stress complete: ${result.toFixed(2)}`;
  } else if (stressConfig.type === 'memory') {
    // Allocate large buffer in chunks and hold for the duration
    const chunkSizeMb = 10;
    const totalChunks = Math.ceil(stressConfig.memoryMb / chunkSizeMb);
    const buffers: Buffer[] = [];
    for (let i = 0; i < totalChunks; i++) {
      buffers.push(Buffer.alloc(chunkSizeMb * 1024 * 1024, i % 256));
    }
    await new Promise<void>((resolve) => setTimeout(resolve, stressConfig.durationMs));
    return `Memory stress complete: allocated ${buffers.length * chunkSizeMb}MB`;
  }
  return 'No stress applied';
}
