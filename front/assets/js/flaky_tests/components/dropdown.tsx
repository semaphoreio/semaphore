import { ComponentChildren } from "preact";
import { useLayoutEffect, useRef, useState } from "preact/hooks";

interface Props {
  title: string;
  button: ComponentChildren;
  buttonClass: string;
  alignRight?: boolean;
  children: (close: () => void) => ComponentChildren;
}

export const Dropdown = ({ title, button, buttonClass, alignRight, children }: Props) => {
  const root = useRef<HTMLDivElement>(null);
  const anchor = useRef<HTMLButtonElement>(null);
  const panel = useRef<HTMLDivElement>(null);
  const [open, setOpen] = useState(false);

  const close = () => {
    setOpen(false);
    anchor.current.focus();
  };

  useLayoutEffect(() => {
    if (!open) return;

    const { left, right } = panel.current.getBoundingClientRect();
    panel.current.style.transform = `translateX(${Math.max(-left, Math.min(0, document.documentElement.clientWidth - right))}px)`;
    panel.current.querySelector<HTMLElement>(`input, select, textarea, a, button`)?.focus();
    const closeOutside = (e: Event) => {
      if (!root.current.contains(e.target as Node)) setOpen(false);
    };
    document.addEventListener(`pointerdown`, closeOutside);
    document.addEventListener(`focusin`, closeOutside);
    return () => {
      document.removeEventListener(`pointerdown`, closeOutside);
      document.removeEventListener(`focusin`, closeOutside);
    };
  }, [open]);

  const onKeyDown = (e: KeyboardEvent) => {
    if (open && e.key === `Escape`) {
      e.stopPropagation();
      close();
    }
  };

  return (
    <div ref={root} className="flaky-dropdown" onKeyDown={onKeyDown}>
      <button ref={anchor} type="button" className={buttonClass} title={title} aria-haspopup="dialog" aria-expanded={open} onClick={() => setOpen(!open)}>
        {button}
      </button>
      {open && <div className="flaky-backdrop" onClick={close}></div>}
      {open &&
        <div ref={panel} role="dialog" aria-label={title} className={`flaky-panel ${alignRight ? `right-0` : `left-0`}`}>
          {children(close)}
        </div>}
    </div>
  );
};
