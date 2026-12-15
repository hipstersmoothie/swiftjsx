// On-device intelligence: Apple's language model (free, private, offline) and
// Vision (text, barcodes, labels, faces, subject cutouts) on images.
//
//   if ((await ai.availability()) === "available") {
//     const reply = await ai.generate("Three names for a goldfish", { onText: setDraft });
//   }
//   const lines = await recognizeText(photo.uri);

import { useEffect, useState } from "react";
import { nativeCall } from "./renderer";
import { listen } from "./services";

/**
 * "available"; "turnedOff" (Apple Intelligence is off in Settings);
 * "downloading" (the model isn't ready yet); "unsupportedDevice" (needs an
 * iPhone 15 Pro or later on iOS 26, and not the simulator on most Macs).
 */
export type AIAvailability = "available" | "turnedOff" | "downloading" | "unsupportedDevice" | "unavailable";

export type GenerateOptions = {
  /** How the model should behave ("You are a cheerful chef. Answer in two sentences."). */
  instructions?: string;
  /** 0 (predictable) … 2 (creative); default about 1. */
  temperature?: number;
  /** Caps the answer's length. */
  maxTokens?: number;
  /** The answer so far, as it's written (for showing it streaming). */
  onText?: (textSoFar: string) => void;
};

/** A JSON Schema subset: object (properties, required), array (items, minItems, maxItems), string (enum), number, integer, boolean; `description` on any. */
export type Schema =
  | { type: "object"; properties: Record<string, Schema>; required?: string[]; description?: string }
  | { type: "array"; items: Schema; minItems?: number; maxItems?: number; description?: string }
  | { type: "string"; enum?: string[]; description?: string }
  | { type: "number" | "integer" | "boolean"; description?: string };

let nextRequest = 1;
let nextSession = 1;

/** Keeps property order (the model writes them in this order). */
function ordered(schema: any): any {
  if (!schema || typeof schema !== "object") return schema;
  if (schema.type === "object" && schema.properties) {
    const properties: Record<string, any> = {};
    for (const key of Object.keys(schema.properties)) properties[key] = ordered(schema.properties[key]);
    return { ...schema, properties, __order: Object.keys(schema.properties) };
  }
  if (schema.type === "array") return { ...schema, items: ordered(schema.items) };
  return schema;
}

async function run(args: Record<string, unknown>, onText?: (text: string) => void): Promise<unknown> {
  const request = nextRequest++;
  const remove = onText
    ? listen("aiText", (event: { request: number; text: string }) => {
        if (event.request === request) onText(event.text);
      })
    : undefined;
  try {
    return await nativeCall("aiGenerate", { ...args, request, stream: !!onText });
  } finally {
    remove?.();
  }
}

export type Chat = {
  /** Sends a message; the model remembers the conversation. Resolves with its reply. */
  send(message: string, options?: { onText?: (textSoFar: string) => void; temperature?: number; maxTokens?: number }): Promise<string>;
  /** Asks for a JSON value in this conversation. */
  sendForObject<T = unknown>(message: string, schema: Schema): Promise<T>;
  /** Frees the conversation. */
  close(): void;
};

export const ai = {
  /** Whether the on-device model can run here. Check before showing AI features, and show something else otherwise. */
  availability(): Promise<AIAvailability> {
    return nativeCall("aiAvailability", {}) as Promise<AIAvailability>;
  },
  /** One answer (no memory between calls). Rejects with a readable reason when the model isn't available or declines. */
  generate(prompt: string, options: GenerateOptions = {}): Promise<string> {
    const { onText, ...rest } = options;
    return run({ ...rest, prompt }, onText) as Promise<string>;
  },
  /**
   * A JSON value shaped by `schema` (the model can't produce anything else):
   * `await ai.generateObject<{ title: string; tags: string[] }>("…", { type: "object", properties: { title: { type: "string" }, tags: { type: "array", items: { type: "string" } } } })`.
   */
  generateObject<T = unknown>(prompt: string, schema: Schema, options: Omit<GenerateOptions, "onText"> = {}): Promise<T> {
    return run({ ...options, prompt, schema: ordered(schema) }) as Promise<T>;
  },
  /** A conversation that remembers what was said (about 4,000 words fit). */
  chat(options: { instructions?: string } = {}): Chat {
    const session = nextSession++;
    return {
      send: (message, more = {}) => {
        const { onText, ...rest } = more;
        return run({ ...rest, prompt: message, session, instructions: options.instructions }, onText) as Promise<string>;
      },
      sendForObject: (message, schema) =>
        run({ prompt: message, session, instructions: options.instructions, schema: ordered(schema) }) as Promise<any>,
      close: () => void nativeCall("aiCloseSession", { session }),
    };
  },
};

/** The model's availability (null while checking). */
export function useAIAvailability(): AIAvailability | null {
  const [availability, setAvailability] = useState<AIAvailability | null>(null);
  useEffect(() => {
    let live = true;
    void ai.availability().then((value) => live && setAvailability(value));
    return () => {
      live = false;
    };
  }, []);
  return availability;
}

// MARK: Vision

/** A region of the image: top-left origin, 0…1 of its width and height. */
export type ImageRegion = { x: number; y: number; width: number; height: number };

/** Text in a photo or screenshot, line by line, in reading order. */
export function recognizeText(
  uri: string,
  options: { languages?: string[]; fast?: boolean } = {},
): Promise<{ text: string; confidence: number; box: ImageRegion }[]> {
  return nativeCall("recognizeText", { ...options, uri }) as Promise<any>;
}

/** QR codes and barcodes in an image: `value` is what they encode; `type` "qr", "ean13", "code128"… */
export function scanBarcodes(uri: string): Promise<{ value: string; type: string; box: ImageRegion }[]> {
  return nativeCall("scanBarcodes", { uri }) as Promise<any>;
}

/** What's in the image ("dog", "beach", "food"…), most likely first. */
export function classifyImage(uri: string, options: { limit?: number } = {}): Promise<{ label: string; confidence: number }[]> {
  return nativeCall("classifyImage", { ...options, uri }) as Promise<any>;
}

/** Where faces are (no identity, just boxes). */
export function detectFaces(uri: string): Promise<{ box: ImageRegion; confidence: number }[]> {
  return nativeCall("detectFaces", { uri }) as Promise<any>;
}

/** The main subject cut out of its background as a transparent PNG (stickers). On a phone; not in the simulator. */
export function removeBackground(uri: string, options: { crop?: boolean } = {}): Promise<{ uri: string; width: number; height: number }> {
  return nativeCall("removeBackground", { ...options, uri }) as Promise<any>;
}
