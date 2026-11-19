import type { ReactNode } from "react";

type Props = { children: ReactNode };

/** the first, slightly bigger paragraph of a page */
export function Lead({ children }: Props) {
  return <p className="my-2 text-lg">{children}</p>;
}

export function H2({ children }: Props) {
  return <h2 className="mt-7 mb-1.5 text-xl font-bold">{children}</h2>;
}

export function H3({ children }: Props) {
  return <h3 className="mt-5 mb-1 text-base font-semibold">{children}</h3>;
}

export function P({ children }: Props) {
  return <p className="my-2">{children}</p>;
}

export function List({ children }: Props) {
  return <ul className="my-2 list-disc space-y-1 pl-6">{children}</ul>;
}
