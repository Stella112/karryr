import React from "react";
import { Composition } from "remotion";
import { KarryrDemo, totalFrames } from "./Video";
import { FPS } from "./ui";

export const Root: React.FC = () => (
  <Composition id="KarryrDemo" component={KarryrDemo} durationInFrames={totalFrames} fps={FPS} width={1920} height={1080} />
);
