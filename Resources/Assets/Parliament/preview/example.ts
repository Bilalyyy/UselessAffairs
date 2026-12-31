import { toast } from '../debate/toast';
import { drawLink, rehearsalCast } from './draw';
import { breakfastExhibit } from './exhibit';
import { openGallery } from './gallery';

const draw = document.querySelector<HTMLButtonElement>('#draw')!;
draw.hidden = false;
draw.onclick = () => location.assign(drawLink(new URL(location.href)));

async function rehearse() {
  const cast = rehearsalCast(new URLSearchParams(location.search), {
    motion: 'Beatrice Ashford',
    opposition: 'Eleanor Pritchard',
    speaker: 'Sir Reginald Whitmore',
  });
  await openGallery({ ...toast, cast }, breakfastExhibit);
}

rehearse().catch((error) => {
  const notice = document.querySelector<HTMLElement>('#notice')!;
  notice.textContent = 'The gallery could not open. Check the cast, model files and WebGL 2 support. ';
  const reset = document.createElement('a');
  reset.href = 'index.html';
  reset.textContent = 'Restore the original sitting';
  notice.append(reset);
  console.error(error);
});
