import { Group } from 'three';
import { head } from './head';
import { arms } from './instruments';
import { wardrobe } from './palette';
import { uniform } from './uniform';

export function cymbalist() {
  const m = wardrobe();
  const root = new Group();
  root.name = 'Cymbalist';
  root.scale.setScalar(0.01);
  root.add(uniform(m), head(m), ...arms(m));
  return root;
}
