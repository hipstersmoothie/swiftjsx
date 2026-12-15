// Tools for making things: photo filters, a drawing canvas (Apple Pencil or
// finger), and opening and saving files.

import type { FC } from "react";
import type { ColorValue, Modifiers } from "./components";
import { nativeCall, type HostInstance } from "./renderer";
import type { Ref } from "react";

const host = <P,>(tag: string) => tag as unknown as FC<P>;

export type ImageFilter =
  | { type: "mono" | "noir" | "chrome" | "fade" | "instant" | "process" | "tonal" | "transfer" | "invert" | "comic" | "thermal" | "xray" }
  | { type: "sepia" | "vignette" | "blur" | "sharpen" | "pixelate" | "crystallize" | "bloom" | "posterize" | "vibrance" | "hue" | "grain" | "edges"; amount?: number }
  | {
      type: "adjust";
      /** -1…1 (0 none). */ brightness?: number;
      /** 0…2 (1 none). */ contrast?: number;
      /** 0…2 (1 none; 0 is black and white). */ saturation?: number;
      /** Stops (+1 is twice as bright). */ exposure?: number;
      /** -1 (cool) … 1 (warm). */ warmth?: number;
    };

/**
 * Applies filters in order to a photo (`uri` from pickPhoto/takePhoto, an
 * https image, or a drawing) and returns the result as a new photo. `amount`
 * is 0…1 for the ones that take it. The longer side is kept to `maxSize` (2000).
 */
export function filterImage(
  uri: string,
  filters: ImageFilter[],
  options: { maxSize?: number; format?: "jpeg" | "png" } = {},
): Promise<{ uri: string; width: number; height: number }> {
  return nativeCall("filterImage", { ...options, uri, filters }) as Promise<any>;
}

export type PickedFile = {
  name: string;
  /** MIME type ("text/csv", "application/pdf"…). */
  type: string;
  size: number;
  /** Text files (txt, csv, json, md) and a PDF's text. */
  text?: string;
  /** PDFs: how many pages. */
  pages?: number;
  /** Other files (and PDFs) as a `data:` URL. */
  uri?: string;
};

/**
 * The person picks a file from Files, iCloud Drive and the like (no
 * permission needed). `types`: "pdf", "text", "csv", "json", "image",
 * "audio", "markdown", "any", or file extensions. Up to 10 MB. Resolves []
 * when cancelled.
 */
export function pickFiles(options: { types?: string[]; multiple?: boolean } = {}): Promise<PickedFile[]> {
  return nativeCall("pickFile", options) as Promise<PickedFile[]>;
}

/** One file, or null when cancelled. */
export async function pickFile(options: { types?: string[] } = {}): Promise<PickedFile | null> {
  return (await pickFiles({ ...options, multiple: false }))[0] ?? null;
}

/**
 * Saves a file where the person chooses (Files, iCloud Drive…): `text`
 * (a .txt, .csv, .json, .md…) or `uri` (a `data:` URL: an image, a recording).
 * Resolves "saved" or "cancelled". (To send it to another app, use `share`.)
 */
export function exportFile(file: { name: string; text?: string; uri?: string }): Promise<"saved" | "cancelled"> {
  return nativeCall("exportFile", file) as Promise<"saved" | "cancelled">;
}

export type DrawingTool = {
  type?: "pen" | "pencil" | "marker" | "monoline" | "fountainPen" | "watercolor" | "crayon" | "eraser";
  color?: ColorValue;
  /** Points (default 6). */
  width?: number;
};

/**
 * A drawing surface (PencilKit): Apple Pencil, and fingers unless
 * `fingerDrawing={false}`. Set `tool`, or show Apple's palette with
 * `toolPicker`. Give it a size. The ref has `exportDrawing()`, which returns a PNG
 * `{ uri }`, plus `clearDrawing()`, `undo()`, `redo()` and `getDrawing()`, which
 * returns a string you can save and give back as `drawing` to keep editing.
 * `onChange({ strokes })` fires after each stroke. On a Mac it shows a placeholder.
 */
export const DrawingCanvas = host<
  Modifiers & {
    tool?: DrawingTool;
    toolPicker?: boolean;
    fingerDrawing?: boolean;
    ruler?: boolean;
    /** A saved drawing (from `getDrawing()`) to show and keep editing. */
    drawing?: string;
    onChange?: (event: { strokes: number }) => void;
    ref?: Ref<HostInstance>;
  }
>("DrawingCanvas");
