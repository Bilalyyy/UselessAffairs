// Balance reading length against natural breaks. Penalties are expressed
// in squared characters, like the distance from the target length.
const targetLength = 64;
const maxLength = 80;

function breakPenalty(previous: string, following?: string) {
  if (!following || /[.,;:!?]$/.test(previous)) return 0;
  if (/^[A-Z]/.test(previous) && /^[A-Z]/.test(following)) return 2400;
  if (/^(and|but|if|from|for|to|shall|would|will|yet|whose|that)$/i.test(following)) return 350;
  return 750;
}

// Work backwards so each candidate also accounts for the pages that follow.
export function captions(words: string[]) {
  const cost = new Array<number>(words.length + 1).fill(Infinity);
  const next = new Array<number>(words.length);
  cost[words.length] = 0;
  for (let start = words.length - 1; start >= 0; start--) {
    let length = -1;
    for (let end = start + 1; end <= words.length; end++) {
      length += words[end - 1].length + 1;
      if (length > maxLength && end > start + 1) break;
      const total = (length - targetLength) ** 2 + breakPenalty(words[end - 1], words[end]) + cost[end];
      if (total < cost[start]) {
        cost[start] = total;
        next[start] = end;
      }
    }
  }

  // Give longer words their share of reading time without splitting them.
  const pages: { text: string; until: number }[] = [];
  const characters = words.join(' ').length;
  let consumed = 0;
  for (let start = 0; start < words.length; start = next[start]) {
    const end = next[start];
    const text = words.slice(start, end).join(' ');
    consumed += text.length + (start === 0 ? 0 : 1);
    pages.push({ text, until: (end / words.length + consumed / characters) / 2 });
  }
  return pages;
}
