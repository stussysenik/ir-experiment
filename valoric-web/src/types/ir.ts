// IR v0.1 types — derived from schema/ir.schema.json
// These mirror the Nim IR types but in TypeScript form.

export type Op = 'eq' | 'neq' | 'gt' | 'lt' | 'truthy' | 'falsy';
export type NodeDirection = 'vertical' | 'horizontal';
export type TextVariant = 'title' | 'body' | 'caption' | 'whimsy';

export interface Binding {
  $bind: string;
}

export interface Copy {
  $copy: string;
}

export type BindableString = string | Binding | Copy;
export type BindableInt = number | Binding;
export type Scalar = string | number | boolean | null | Binding | Copy;

export interface Condition {
  path: string;
  op: Op;
  value?: Scalar;
}

export interface ActionSet {
  do: 'set';
  path: string;
  value: Scalar;
}

export interface ActionToggle {
  do: 'toggle';
  path: string;
}

export interface ActionAppend {
  do: 'append';
  path: string;
  value: Scalar;
}

export interface ActionRemoveAt {
  do: 'removeAt';
  path: string;
  index: BindableInt;
}

export interface ActionNavigate {
  do: 'navigate';
  screen: string;
}

export interface ActionAlert {
  do: 'alert';
  message: BindableString;
}

export type Action =
  | ActionSet
  | ActionToggle
  | ActionAppend
  | ActionRemoveAt
  | ActionNavigate
  | ActionAlert;

export interface IntentParam {
  type: 'string' | 'int' | 'bool';
}

export interface Intent {
  title: string;
  params?: Record<string, IntentParam>;
  run: Action[];
}

export interface IntentMap {
  [id: string]: Intent;
}

// Nodes
export interface StackNode {
  type: 'stack';
  direction: NodeDirection;
  children: IRNode[];
  gap?: number;
  align?: string;
  id?: string;
  styleHints?: string[];
}

export interface GridNode {
  type: 'grid';
  columns: number;
  children: IRNode[];
  gap?: number;
  id?: string;
  styleHints?: string[];
}

export interface TextNode {
  type: 'text';
  value: BindableString;
  variant?: TextVariant;
  id?: string;
  styleHints?: string[];
}

export interface ImageNode {
  type: 'image';
  src: BindableString;
  alt: BindableString;
  id?: string;
  styleHints?: string[];
}

export interface ButtonNode {
  type: 'button';
  label: BindableString;
  onTap: Action[];
  id?: string;
  styleHints?: string[];
}

export interface InputNode {
  type: 'input';
  bind: string;
  placeholder?: string;
  id?: string;
  styleHints?: string[];
}

export interface ListNode {
  type: 'list';
  source: string;
  item: IRNode;
  id?: string;
  styleHints?: string[];
}

export interface ConditionalNode {
  type: 'conditional';
  if: Condition;
  then: IRNode;
  else?: IRNode;
  id?: string;
  styleHints?: string[];
}

export interface SpacerNode {
  type: 'spacer';
  size?: number;
  id?: string;
  styleHints?: string[];
}

export type IRNode =
  | StackNode
  | GridNode
  | TextNode
  | ImageNode
  | ButtonNode
  | InputNode
  | ListNode
  | ConditionalNode
  | SpacerNode;

export interface Screen {
  id: string;
  root: IRNode;
}

export interface Derived {
  from: string;
  where?: { path: string; op: Op; value?: Scalar };
  flatMap?: string;
  groupBy?: string;
}

export interface Theme {
  palette: {
    bg: string;
    surface: string;
    primary: string;
    accent: string;
    text: string;
    muted: string;
  };
  typography: {
    titleFont: string;
    bodyFont: string;
    scale: number;
  };
  shape: {
    radius: string;
    borderWidth: string;
  };
  motion: {
    transition: string;
    confetti?: boolean;
  };
  voice?: Record<string, string>;
}

export interface IRDocument {
  irVersion: '0.1';
  meta: {
    name: string;
    id: string;
  };
  theme: Theme;
  state: Record<string, any>;
  derived?: Record<string, Derived>;
  intents?: IntentMap;
  screens: Screen[];
  entry: string;
}
