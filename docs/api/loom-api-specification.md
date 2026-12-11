# Loom API アーキテクチャおよび仕様書

**モジュール:** `dowdiness/loom`
**対象ツールチェーン:** MoonBit 1.0 (`1.0.0-rc1+`)
**対象読者:** Loom を初めて触るコントリビュータ、および Loom 上で新しい言語パーサーを構築する開発者

## 1. 概要と設計思想

Loom は、MoonBit 向けの汎用インクリメンタルパーサーフレームワークです。言語ごとの字句解析器（レクサー）と構文規則を与えることで、編集に追従するロスレス具象構文木（CST: Concrete Syntax Tree）、構造化診断情報（Diagnostic）、サブツリー再利用、エラー回復、および任意のリアクティブ連携を提供します。

### 基盤モジュールとの関係

Loom は責務を明確に分けた4つの基盤モジュールの上に構築されています。

| モジュール | 役割 | 
| ----- | ----- | 
| `dowdiness/seam` | 言語非依存のロスレス CST 表現（不変の緑木 `CstNode` と位置情報付きビュー `SyntaxNode`、種別トレイト群） | 
| `dowdiness/diagnostic` | ドキュメント識別子 `SourceId`、UTF-16 範囲 `TextRange`、構造化診断 `Diagnostic`、レンダリング基盤 | 
| `dowdiness/text_change` | UTF-16 コード単位座標に基づくテキスト編集表現（単一編集 `TextChange` とアトミック複数編集 `ChangeSet`） | 
| `dowdiness/incr` | Salsa 風のリアクティブ計算グラフ（`Runtime`, `Derived`）。`dowdiness/loom/reactive` のみが依存 | 

### 6つの設計原則

1. **ロスレス CST を唯一の核にする**: パーサーの責務は「ソース文字列と編集差分から、常に完全な CST（`@seam.SyntaxNode`）と診断集合（`DiagnosticSet`）を生成・更新すること」に集中します。AST への変換や意味解析は CST の上に独立した層として接続します。

2. **全域・決定的・ロスレスな字句解析**: レクサーはあらゆる入力（途中入力や不正文字を含む）に対して必ず終了し、空白やコメントを含むすべての文字を隙間なく覆う `LexResult[T]` を返します。字句エラーは例外ではなくエラートークンと診断情報としてデータで表現します。

3. **単一の編集モデル（`ChangeSet` 一貫性）**: 単一編集、マルチカーソルの一括編集、全文置換のすべてを `dowdiness/text_change` で表現し、リアクティブ遷移やプロジェクション ID 追従まで一貫して `ChangeSet` を伝播します。

4. **コンパイル時の所有権と不変性**: スナップショットなどの値型は MoonBit の `pub struct`（外部読み取り専用）で公開し、所有する配列は `ReadOnlyArray[T]`、受け取る配列引数は `ArrayView[T]` を用いて、ゼロコピーかつ内部バッファ破壊不能な境界を型で保証します。

5. **4層に分離されたゼロコストエラーハンドリング**: 入力テキストの誤り、呼び出し規約違反、文法内部の制御フロー、内部不変条件違反をそれぞれ最適な言語機能で表現します。

6. **MoonBit 1.0 イディオムの徹底**: 統一コンストラクタ `Type::Type(...)`、省略可能引数の転送（`label?` / `label?=`）、カスケード演算子（`..`）と調和する `Unit` 返し DSL、エラー多相（`raise?`）と `defer` / `errdefer`、`#callsite(autofill(loc))` を全面的に活用します。

## 2. エラーモデル

Loom では性質の異なる4種類のエラーを厳格に分離しています。

| 分類 | 表現方法 | 境界と振る舞い | 
| ----- | ----- | ----- | 
| **入力ソースの誤り**（ユーザーコードの構文・字句ミス） | データ（`DiagnosticSet` + 回復済み `SyntaxNode`） | `Parser` の境界では絶対に `raise` しません。壊れた入力でも必ず有効な `ParseSnapshot` を返します。診断数が `max_errors` に達した場合は上限到達の診断を1件記録し、それ以降の診断追加を抑制して解析を安全に完了します。 | 
| **呼び出し規約の違反**（ソース不一致、レンダリング解決失敗） | 具象 `suberror`（`SourceMismatch`, `DiagnosticRenderError`） | `raise E` で通知します。状態変更を伴う `Parser::apply_changes` は `errdefer` により、失敗時に直前の受理済みスナップショットを一切汚さないことを保証します。 | 
| **文法内部の制御フロー**（投機的バックトラック、同期点リカバリ） | 具象 `suberror`（`Backtrack`, `Recover`）+ `raise?` | `SyntaxContext` のコンビネータ（`try_parse`, `recover`）で捕捉されます。これらを使わない通常の文法規則は `noraise` のまま書けます。 | 
| **内部不変条件の違反**（`LexStep` の非正長・範囲外、二重 `wrap`、イベント列の破綻） | `abort` | フレームワークや文法ドライバのバグを示します。サイレントクランプで隠蔽せず即座に検出します。 | 

## 3. パッケージ構成

Loom は依存関係が単方向となる4つのパッケージで構成されます。

| パッケージ | 責務 | 主な公開型 | 
| ----- | ----- | ----- | 
| `dowdiness/loom` | 増分 CST パーサー本体、言語定義、全域字句解析、構造化構文解析 DSL、メモ化 CST フォールド（`@incr` 非依存） | `TokenKinds`, `SyntaxKinds`, `Lexer[T]`, `StatefulLexer[T]`, `Language[T, K]`, `Parser`, `ParseSnapshot`, `DiagnosticSet`, `SourceMismatch`, `CstFold[Ast]`, `SyntaxContext[T, K]`, `CompletedMarker`, `ReuseScope`, `Backtrack`, `Recover` | 
| `dowdiness/loom/reactive` | `@incr` リアクティブグラフ連携、AST 派生セル、Last-good セマンティック監視 | `ReactiveParser`, `Accepted[M]`, `AnalysisDecision[M, R]`, `AnalysisState[M, R]`, `SemanticWatch[M, R]` | 
| `dowdiness/loom/projection` | 編集差分（`ChangeSet`）を跨いだ構文葉ノードの安定 ID 維持 | `LeafSpan`, `IdentifiedLeaf[Id]`, `IdentityBaseline[Id]`, `StringIdPool` | 
| `dowdiness/loom/testing` | 増分パースと全パースの等価性検証ヘルパー | `assert_changes_match_full_parse` | 

バッチ処理・コンパイラ・組み込み環境などリアクティブグラフが不要な用途では `dowdiness/loom` のみで完結します。IDE やライブエディタなどリアクティブな差分伝播が必要な場合に `dowdiness/loom/reactive` を追加します。構文規則は `SyntaxContext[T, K]` に対して直接 MoonBit で記述するか、コード生成器 `loomgen` から MoonBit の構文解析関数を静的生成して利用します。

## 4. コアパッケージ（`dowdiness/loom`）

### 4.1 言語の静的契約（トレイト）

言語のトークン型 `T` と構文種別型 `K` に静的に紐づく定数・分類・表示名はトレイトとして定義します。手書きで実装できるほか、Loom 付属のコード生成器 `loomgen` を使って自動生成することもできます。

```
pub(open) trait TokenKinds : Eq + Show + @seam.ToRawKind {
  fn eof() -> Self
  fn error() -> Self
  fn trivia() -> ReadOnlyArray[Self]
}

pub(open) trait SyntaxKinds : @seam.ToRawKind {
  fn root() -> Self
  fn error() -> Self
  fn incomplete() -> Self = _                  // default: Self::error()
}








```

* `TokenKinds::eof()`: 入力終端を表す番兵トークン。`Show` は `expect` 系の診断メッセージにおけるトークン表示名に使用されます。

* `SyntaxKinds::root()`: CST ルートノードの種別。

* `SyntaxKinds::error()` / `incomplete()`: エラー回復時および入力途切れ（EOF 打ち切り）時に挿入されるノード種別。

* `TokenKinds::trivia()`: トリビアとして扱うトークン種別の一覧。`Language` 構築時に `@seam.CstMetadataPolicy` として1度だけ事前計算・キャッシュされ、入力テキストに依らず言語単位で一定のポリシーを保証します。

### 4.2 字句解析

すべての位置・長さは MoonBit の `String` に一致する **UTF-16 コード単位** で表されます。言語作者は `Lexer[T]` の3つの方式から、対象言語の性質に合うものを1つ選びます。

* **`Stateless`**: 文脈自由なステップ関数 `(StringView) -> LexStep[T]`。各トークンが残りの文字列スライスのみに依存するため、編集時は変更範囲の周辺だけ自動で局所再字句解析されます。

* **`Stateful`**: 純粋な状態遷移関数 `(StringView, M) -> (LexStep[T], M)` を `StatefulLexer[T]` で包んだもの。Loom はトークンごとのモード `M` を記録し、`can_resume(mode)` が真になる境界から増分再字句解析を再開・収束させます。

* **`Batch`**: ソース全体を一括でロスレス字句解析する `(@diagnostic.SourceId, String) -> LexResult[T]`。外部の既存レクサーを組み込む際に使用します。

ステップ関数は次の3つの契約を満たします。

1. **決定性**: 同じ入力スライス（および同じモード）に対して常に同じ `LexStep` を返す。

2. **厳密進行**: `Done` 以外では必ず1コード単位以上消費し、UTF-16 サロゲートペアの途中で分割しない。

3. **全域・ロスレス性**: 例外を投げず、空白・コメントを含む全文字を隙間なくトークン化し、不正入力は `Invalid`、入力途切れは `Incomplete` で返す。

```
pub(all) enum LexStep[T] {
  Token(T, len~ : Int32)
  Invalid(offset~ : Int32, len~ : Int32, message~ : String)
  Incomplete(expected~ : String)
  Done
}

#derive(Eq, @debug.Debug)
pub struct TokenInfo[T] {
  token : T
  len : Int32
}
pub fn[T] TokenInfo::TokenInfo(token : T, len~ : Int32) -> TokenInfo[T]

#derive(Eq, @debug.Debug)
pub struct LexResult[T] { /* private */ }
pub fn[T] LexResult::LexResult(
  tokens : ArrayView[TokenInfo[T]],
  diagnostics? : DiagnosticSet,
) -> LexResult[T]
pub fn[T] LexResult::tokens(self : LexResult[T]) -> ReadOnlyArray[TokenInfo[T]]
pub fn[T] LexResult::starts(self : LexResult[T]) -> ReadOnlyArray[Int32]
pub fn[T] LexResult::diagnostics(self : LexResult[T]) -> DiagnosticSet

pub struct StatefulLexer[T] {
  // private fields
}
pub fn[T : TokenKinds, M : Eq] StatefulLexer::StatefulLexer(
  initial_mode~ : M,
  step~ : (StringView, M) -> (LexStep[T], M),
  can_resume? : (M) -> Bool,
) -> StatefulLexer[T]

pub(all) enum Lexer[T] {
  Stateless((StringView) -> LexStep[T])
  Stateful(StatefulLexer[T])
  Batch((@diagnostic.SourceId, String) -> LexResult[T])
}








```

* `LexStep::Invalid` の `offset` と `len` は現在の `StringView` 先頭からの相対位置です。文字列リテラル途中の不正エスケープ（例：`"hello \q world"` の `\q`）なども正確に指し示せます。

* `StatefulLexer` は必要な状態をすべて不変なモード値 `M` に収めることで、任意のトークン境界での安全なチェックポイント保存と増分再開を保証します。

### 4.3 言語定義

`Language[T, K]` は、ある言語をインクリメンタルに構文解析するための全設定を1つに束ねた不変の値です。通常はモジュールレベルの `pub let` として1つ定義します。

```
pub struct Language[T, K] {
  // private fields
}
pub fn[T, K] Language::Language(
  lexer~ : Lexer[T],
  parse~ : (SyntaxContext[T, K]) -> Unit,
  reuse_threshold? : Int32,
  max_errors? : Int32,
) -> Language[T, K]
pub fn[T : TokenKinds, K : SyntaxKinds] Language::parse_once(
  self : Language[T, K],
  source_id : @diagnostic.SourceId,
  source : String,
) -> ParseSnapshot





```

* `reuse_threshold`: サブツリー再利用の対象とする最小コード単位長（既定値 16）。

* `max_errors`: 1回のパースあたりの診断記録上限（既定値 50）。上限到達時は上限到達の診断を1件記録した上で以降の診断追加を抑制し、構文解析自体は `noraise` のまま安全に完了します。

先読み範囲の依存追跡は `SyntaxContext` がすべての `peek` 系呼び出しに対して自動で行うため、言語定義側での手動フラグ指定は不要です。

### 4.4 増分パーサー・スナップショット・メモ化フォールド

`Parser` は、安定した `@diagnostic.SourceId` を持つ1ドキュメントのライブな増分解析状態を保持します。更新のたびに不変の `ParseSnapshot` を返し、各フィールドは `pub struct` として直接読み取れます。

```
#derive(Eq, @debug.Debug)
pub suberror SourceMismatch

#derive(Eq, @debug.Debug)
pub struct DiagnosticSet {
  // private fields
}
pub fn DiagnosticSet::empty() -> DiagnosticSet
pub fn DiagnosticSet::is_empty(self : DiagnosticSet) -> Bool
pub fn DiagnosticSet::length(self : DiagnosticSet) -> Int32
pub fn DiagnosticSet::items(self : DiagnosticSet) -> ReadOnlyArray[@diagnostic.Diagnostic]
pub fn DiagnosticSet::format(self : DiagnosticSet) -> Array[String]
pub fn DiagnosticSet::format_with_line_col(self : DiagnosticSet, index : @diagnostic.LineIndex) -> Array[String]
pub fn[R : @diagnostic.SourceResolver] DiagnosticSet::render_plain(
  self : DiagnosticSet,
  resolver : R,
) -> String raise @diagnostic.DiagnosticRenderError

#derive(Eq, @debug.Debug)
pub struct ParseSnapshot {
  source_id : @diagnostic.SourceId
  source : String
  syntax : @seam.SyntaxNode
  diagnostics : DiagnosticSet
  reuse_count : Int32
  revision : Int32
}

pub struct Parser {
  // private fields
}
pub fn[T : TokenKinds, K : SyntaxKinds] Parser::Parser(
  source_id : @diagnostic.SourceId,
  source : String,
  language : Language[T, K],
) -> Parser
pub fn Parser::snapshot(self : Parser) -> ParseSnapshot
pub fn Parser::apply_changes(
  self : Parser,
  changes : @text_change.ChangeSet,
) -> ParseSnapshot raise SourceMismatch
pub fn Parser::replace_source(self : Parser, source : String) -> ParseSnapshot








```

* `apply_changes(changes)`: 検証済みの `ChangeSet`（単一・複数編集共通）をアトミックに適用します。ソース長が一致しない場合は `SourceMismatch` を送出し、`errdefer` により直前の受理済み状態が完全に保たれます。

* `replace_source(source)`: 構造化された編集差分がない場合にソース全文を置き換えます。

CST から型付き AST へ変換する際は、再利用されたサブツリーの変換結果を自動メモ化する `CstFold[Ast]` を利用できます。

```
#derive(Eq, @debug.Debug)
pub struct FoldStats {
  reused : Int32
  recomputed : Int32
}

pub struct CstFold[Ast] {
  // private fields
}
pub fn[Ast] CstFold::CstFold(
  (@seam.SyntaxNode, (@seam.SyntaxNode) -> Ast) -> Ast,
) -> CstFold[Ast]
pub fn[Ast] CstFold::fold(self : CstFold[Ast], node : @seam.SyntaxNode) -> Ast
pub fn[Ast] CstFold::stats(self : CstFold[Ast]) -> FoldStats








```

### 4.5 構造化構文解析 DSL（`SyntaxContext`, `CompletedMarker`）

文法規則は `SyntaxContext[T, K]` を受け取る関数として記述します。DSL 全体は直交する最小限のプリミティブで構成され、次の4つの一貫した約束に従います。

1. **有意トークンと生ストリームの分離**: `peek`, `peek_ahead`, `peek_past`, `at`, `at_immediately` はトリビアを飛ばして有意トークンを調べます（`at_immediately` は直前にトリビアを挟まない隣接一致）。

2. **進める操作と判定する操作の分離**: トークン消費・挿入・期待（`bump`, `expect`, `insert_*`）は `Unit` を返し、MoonBit のカスケード演算子 `..` で連鎖できます。分岐判定（`at`, `eat`）は `Bool` を返します。

3. **エラー多相（`raise?`）**: `node`, `lookahead`, `with_reuse_scope` はコールバックが送出するエラーを透過に伝播し、エラーを投げない規則では `noraise` のまま動作します。

4. **構造化されたノード開閉（閉じ忘れ不能）**: ノードの構築はすべてスコープ付きの `ctx.node(kind, body)`、`ctx.recover(kind, sync_at~, body)`、および左再帰用の `ctx.wrap(completed, kind, body)` で行います。手動で開閉するハンドルを持たないため、未クローズや二重クローズが型とスコープの構造上発生しません。

```
pub(all) suberror Backtrack
pub(all) suberror Recover

pub struct CompletedMarker { /* private */ }

#derive(Eq, Hash)
pub struct ReuseScope { /* private */ }
pub fn[C : Hash] ReuseScope::ReuseScope(
  value : C,
  parent? : ReuseScope,
) -> ReuseScope


pub struct SyntaxContext[T, K] { /* private */ }

// 先読み（有意トークン）
pub fn[T : TokenKinds, K] SyntaxContext::peek(self : SyntaxContext[T, K]) -> T
pub fn[T : TokenKinds, K] SyntaxContext::peek_ahead(self : SyntaxContext[T, K], offset : Int32) -> T
pub fn[T : TokenKinds, K] SyntaxContext::peek_past(self : SyntaxContext[T, K], skip : (T) -> Bool) -> T
pub fn[T : TokenKinds, K] SyntaxContext::at(self : SyntaxContext[T, K], token : T) -> Bool
pub fn[T : TokenKinds, K] SyntaxContext::at_immediately(self : SyntaxContext[T, K], token : T) -> Bool
pub fn[T : TokenKinds, K] SyntaxContext::at_eof(self : SyntaxContext[T, K]) -> Bool
pub fn[T : TokenKinds, K] SyntaxContext::current_text(self : SyntaxContext[T, K]) -> StringView
pub fn[T : TokenKinds, K] SyntaxContext::current_range(self : SyntaxContext[T, K]) -> @diagnostic.TextRange

// トークン消費とプレースホルダ挿入
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::bump(self : SyntaxContext[T, K], kind : K) -> Unit
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::bump_as_error(self : SyntaxContext[T, K]) -> Unit
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::eat(self : SyntaxContext[T, K], token : T, as_~ : K) -> Bool
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::expect(self : SyntaxContext[T, K], token : T, as_~ : K) -> Unit
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::expect_immediately(self : SyntaxContext[T, K], token : T, as_~ : K) -> Unit
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::expect_or_recover(self : SyntaxContext[T, K], token : T, as_~ : K) -> Unit raise Recover
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::bump_while(self : SyntaxContext[T, K], pred : (T) -> Bool, as_~ : K) -> Unit
pub fn[T, K : SyntaxKinds] SyntaxContext::insert_empty(self : SyntaxContext[T, K], kind : K) -> Unit

// 構造化ノード・バックトラック・エラー回復
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::node(
  self : SyntaxContext[T, K],
  kind : K,
  body : () -> Unit raise?,
) -> CompletedMarker raise?
pub fn[T, K : SyntaxKinds] SyntaxContext::wrap(
  self : SyntaxContext[T, K],
  completed : CompletedMarker,
  kind : K,
  body : () -> Unit raise?,
) -> CompletedMarker raise?
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::recover(
  self : SyntaxContext[T, K],
  kind : K,
  sync_at~ : (T) -> Bool,
  body : () -> Unit raise Recover,
) -> CompletedMarker
pub fn[T, K, R] SyntaxContext::try_parse(
  self : SyntaxContext[T, K],
  body : () -> R raise Backtrack,
) -> R?
pub fn[T, K, R] SyntaxContext::lookahead(
  self : SyntaxContext[T, K],
  body : () -> R raise?,
) -> R raise?
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::skip_until(self : SyntaxContext[T, K], stop : (T) -> Bool) -> Int32
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::skip_until_balanced(
  self : SyntaxContext[T, K],
  open : (T) -> Bool,
  close : (T) -> Bool,
) -> Int32

// 文脈依存サブツリー再利用スコープ
pub fn[T, K, R] SyntaxContext::with_reuse_scope(
  self : SyntaxContext[T, K],
  scope : ReuseScope,
  body : () -> R raise?,
) -> R raise?

// 診断報告
pub fn[T, K] SyntaxContext::report(self : SyntaxContext[T, K], diagnostic : @diagnostic.Diagnostic) -> Unit
pub fn[T : TokenKinds, K] SyntaxContext::error_at_current(
  self : SyntaxContext[T, K],
  message : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit
pub fn[T, K] SyntaxContext::error_at(
  self : SyntaxContext[T, K],
  range : @diagnostic.TextRange,
  message : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit
pub fn[T : TokenKinds, K] SyntaxContext::error_expected(
  self : SyntaxContext[T, K],
  expected : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit








```

* **文脈依存の再利用（`with_reuse_scope`）**: インデント深さや引用ネスト等の構文外文脈を `Hash` 実装済みの任意の値で `ReuseScope` に包み、「同じ文脈下でのみサブツリーを再利用する」条件を宣言します。ノード内の先読み範囲（`peek` / `peek_ahead` / `at` 等）は `SyntaxContext` が自動記録し、先読み先が編集されたノードの誤再利用を防ぎます。

## 5. リアクティブ連携（`dowdiness/loom/reactive`）

`ReactiveParser` は内部に `@loom.Parser` を専有保持し、各スナップショットを `@incr` のリアクティブグラフへ公開します。外部から内部の `Parser` に直接触れない構造にすることで、リアクティブセルとの状態乖離を構造的に防ぎます。

`runtime` を省略するとパーサー専用の `@cells.Runtime` を生成し、`runtime=rt` を渡すと既存の呼び出し側ランタイムへ合流します。下流の派生セルは必ず `parser.runtime()` 上に構築します。

```
pub struct ReactiveParser { /* private */ }
pub fn[T : @loom.TokenKinds, K : @loom.SyntaxKinds] ReactiveParser::ReactiveParser(
  source_id : @diagnostic.SourceId,
  source : String,
  language : @loom.Language[T, K],
  runtime? : @cells.Runtime,
) -> ReactiveParser
pub fn ReactiveParser::runtime(self : ReactiveParser) -> @cells.Runtime
pub fn ReactiveParser::snapshot(self : ReactiveParser) -> @cells.Derived[@loom.ParseSnapshot]
pub fn ReactiveParser::source(self : ReactiveParser) -> @cells.Derived[String]
pub fn ReactiveParser::syntax_tree(self : ReactiveParser) -> @cells.Derived[@seam.SyntaxNode]
pub fn ReactiveParser::diagnostics(self : ReactiveParser) -> @cells.Derived[@loom.DiagnosticSet]

pub fn ReactiveParser::apply_changes(
  self : ReactiveParser,
  changes : @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch
pub fn ReactiveParser::replace_source(self : ReactiveParser, source : String) -> Unit

pub fn[Ast : Eq] ReactiveParser::derive_ast(
  self : ReactiveParser,
  fold : @loom.CstFold[Ast],
) -> @cells.Derived[Ast]








```

`Eq` を実装する AST 型は `derive_ast` によりバックデート（出力不変時の下流再計算スキップ）付きで派生できます。クロージャや参照を含み `Eq` を実装しにくい AST 型は、`syntax_tree()` を購読する独自セルや下記の `SemanticWatch` で扱います。

### Last-Good セマンティック監視

編集途中の壊れた入力でも、UI や型検査器が「直近の有効なセマンティックモデル」を維持したい場面があります。`watch_semantic` は候補評価・直前の受理済みベースラインからの累積差分 `ChangeSet` の管理・受理済み状態の保持を一括で担います。

```
pub struct Accepted[M] {
  value : M
  snapshot : @loom.ParseSnapshot
}

pub(all) enum AnalysisDecision[M, R] {
  Accept(M)
  Reject(R)
}

pub enum AnalysisState[M, R] {
  Current(Accepted[M])
  Rejected(
    revision~ : Int32,
    source~ : String,
    reason~ : R,
    last_accepted~ : Accepted[M]?,
  )
}

pub struct SemanticWatch[M, R] { /* private */ }
pub fn[M, R] ReactiveParser::watch_semantic(
  self : ReactiveParser,
  evaluate : (Accepted[M]?, @loom.ParseSnapshot, @text_change.ChangeSet) -> AnalysisDecision[M, R],
) -> SemanticWatch[M, R]
pub fn[M, R] SemanticWatch::evaluate(self : SemanticWatch[M, R]) -> AnalysisState[M, R]
pub fn[M, R] SemanticWatch::last_state(self : SemanticWatch[M, R]) -> AnalysisState[M, R]?








```

コールバックの第 3 引数 `@text_change.ChangeSet` は、前回の受理済みベースラインから現在のソースに至る編集を常に合成済みの `ChangeSet` として提供します（単一編集・複数編集・全文置換のすべてが同一の型で届きます）。

## 6. 安定 ID プロジェクション（`dowdiness/loom/projection`）

テキストをエディタ上の設定項目・グラフノード・アウトライン要素などへ投影（プロジェクション）する際、文字の挿入や削除を跨いでも既存要素の ID を安定させたい場面があります。`dowdiness/loom/projection` は、前回受理したベースライン（`IdentityBaseline`）と編集差分（`ChangeSet`）を使って新しい葉ノード群（`LeafSpan`）を位置合わせし、本当に新規追加された要素にだけ新しい ID を割り当てます。

```
#derive(Eq, @debug.Debug)
pub struct LeafSpan {
  range : @diagnostic.TextRange
  key : String
}
pub fn LeafSpan::LeafSpan(
  range~ : @diagnostic.TextRange,
  key~ : String,
) -> LeafSpan

#derive(Eq, @debug.Debug)
pub struct IdentifiedLeaf[Id] {
  range : @diagnostic.TextRange
  key : String
  id : Id
}
pub fn[Id] IdentifiedLeaf::IdentifiedLeaf(
  range~ : @diagnostic.TextRange,
  key~ : String,
  id~ : Id,
) -> IdentifiedLeaf[Id]

#derive(Eq, @debug.Debug)
pub struct IdentityBaseline[Id] {
  leaves : ReadOnlyArray[IdentifiedLeaf[Id]]
}
pub fn[Id] IdentityBaseline::IdentityBaseline(
  leaves : ArrayView[IdentifiedLeaf[Id]],
) -> IdentityBaseline[Id]
pub fn[Id] IdentityBaseline::from_leaves(
  leaves : ArrayView[LeafSpan],
  allocate~ : (LeafSpan) -> Id,
) -> IdentityBaseline[Id]
pub fn[Id] IdentityBaseline::realign(
  self : IdentityBaseline[Id],
  leaves : ArrayView[LeafSpan],
  changes : @text_change.ChangeSet,
  allocate~ : (LeafSpan) -> Id,
) -> ReadOnlyArray[IdentifiedLeaf[Id]]
pub fn[Item, Id, StableItem] IdentityBaseline::realign_items(
  self : IdentityBaseline[Id],
  items : ArrayView[Item],
  changes : @text_change.ChangeSet,
  to_leaf~ : (Item) -> LeafSpan,
  attach_id~ : (Item, Id) -> StableItem,
  allocate~ : (LeafSpan) -> Id,
) -> ReadOnlyArray[StableItem]
pub fn[Id] IdentityBaseline::advance(
  self : IdentityBaseline[Id],
  leaves : ArrayView[LeafSpan],
  changes : @text_change.ChangeSet,
  allocate~ : (LeafSpan) -> Id,
) -> IdentityBaseline[Id]

pub struct StringIdPool { /* private */ }
pub fn StringIdPool::StringIdPool(
  format~ : (String, Int32) -> String,
  baseline? : IdentityBaseline[String],
) -> StringIdPool
pub fn StringIdPool::allocate(self : StringIdPool, leaf : LeafSpan) -> String








```

## 7. テスト支援（`dowdiness/loom/testing`）

インクリメンタル最適化（局所再字句解析・自動先読み追跡付きサブツリー再利用）は、編集後ソースを最初から全パースした結果と CST および診断集合が完全に一致しなければなりません。`dowdiness/loom/testing` は呼び出し元のファイル・行番号を自動補完するオラクル検証関数を提供します。

```
#callsite(autofill(loc))
pub fn[T : @loom.TokenKinds, K : @loom.SyntaxKinds] assert_changes_match_full_parse(
  source_id : @diagnostic.SourceId,
  old_source : String,
  changes : @text_change.ChangeSet,
  language : @loom.Language[T, K],
  label? : String,
  loc~ : SourceLoc,
) -> Int32 raise








```

戻り値は増分パースで再利用されたサブツリー数です。最適化の発火を検証するテストでのみこの戻り値をアサートします。

## 8. エンドツーエンド利用ガイド

### 8.1 言語の定義

`TokenKinds` と `SyntaxKinds` を実装し（または `loomgen` で生成し）、`Lexer[T]` とルート構文解析関数を `Language[T, K]` にまとめます。

```
pub impl @loom.TokenKinds for Token with eof() { EOF }
pub impl @loom.TokenKinds for Token with error() { Error }
pub impl @loom.TokenKinds for Token with trivia() { [Whitespace] }

pub impl @loom.SyntaxKinds for SyntaxKind with root() { Document }
pub impl @loom.SyntaxKinds for SyntaxKind with error() { ErrorNode }

let markdown_lexer = @loom.StatefulLexer(
  initial_mode=LineStart,
  step=step_markdown_token,
  can_resume=mode => mode == LineStart,
)

pub let markdown_language : @loom.Language[Token, SyntaxKind] = @loom.Language(
  lexer=Stateful(markdown_lexer),
  parse=parse_markdown_document,
)








```

### 8.2 構文規則の記述（カスケード・`wrap`・バックトラック・リカバリ）

`ctx.node(...)`、`ctx.wrap(...)`、カスケード演算子 `..`、および `try_parse` / `recover` を組み合わせることで、文法構造がそのままコードとして読めます。エラーを送出しうるコールバックはアロー関数 `() => { ... }` で記述します。

```
fn parse_let_statement(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> @loom.CompletedMarker {
  ctx.recover(LetStmt, sync_at=is_stmt_boundary, () => {
    ctx
    ..bump(LetKeyword)
    ..expect_or_recover(Ident, as_=IdentToken)
    .expect_or_recover(Eq, as_=EqToken)
    let _ = parse_expression(ctx)
  })
}

fn parse_lambda_params(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> @loom.CompletedMarker? {
  ctx.try_parse(() => {
    let m = ctx.open()
    errdefer m.abandon(ctx)
    guard ctx.eat(LParen, as_=LParenToken) else { raise @loom.Backtrack }
    parse_param_list(ctx)
    guard ctx.eat(RParen, as_=RParenToken) else { raise @loom.Backtrack }
    guard ctx.at(Arrow) else { raise @loom.Backtrack }
    m.complete(ctx, LambdaParams)
  })
}

fn parse_binary(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> @loom.CompletedMarker {
  let mut lhs = parse_atom(ctx)
  while ctx.at(Plus) {
    let expr = lhs.precede(ctx)
    ctx.bump(PlusToken)
    let _ = parse_atom(ctx)
    lhs = expr.complete(ctx, BinaryExpr)
  }
  lhs
}








```

### 8.3 直接パースとリアクティブパース

単体ツールやバッチ処理では `@loom.Parser` を使い、リアクティブな差分伝播や AST 派生が必要な場合は `@reactive.ReactiveParser` を使います。

```
let source_id = @diagnostic.SourceId("doc.md")

// 直接インクリメンタルパース
let parser = @loom.Parser(source_id, "# Hello\n", markdown_language)
let snap = parser.apply(
  @text_change.ReplaceRange(start=7, delete_len=0, inserted=" World"),
)
let root = snap.syntax
let diags = snap.diagnostics

// リアクティブパースとメモ化 AST 派生
let reactive = @reactive.ReactiveParser(source_id, "# Hello\n", markdown_language)
let ast = reactive.derive_ast(@loom.CstFold(markdown_fold_node))
let value = ast.read_or_abort()








```

### 8.4 安定プロジェクション ID の追従

`SourceTransition::changes` をそのまま `IdentityBaseline::realign` に渡すことで、単一編集・複数編集を区別せず葉ノードの ID を位置合わせします。

```
fn update_identities(
  baseline : @projection.IdentityBaseline[String],
  transition : @reactive.SourceTransition,
  leaves : ArrayView[@projection.LeafSpan],
  pool : @projection.StringIdPool,
) -> ReadOnlyArray[@projection.IdentifiedLeaf[String]] {
  baseline.realign(
    transition.source,
    leaves,
    transition.changes,
    allocate=leaf => pool.allocate(leaf),
  )
}








```

### 8.5 増分等価性の検証

```
test "heading edit matches full parse" {
  let source_id = @diagnostic.SourceId("test.md")
  let _ = @testing.assert_incremental_matches_full_parse(
    source_id,
    "# Hello\n",
    @text_change.ReplaceRange(start=7, delete_len=0, inserted=" World"),
    markdown_language,
  )
}








```

## 9. Implementation Additions (Verified Across All 9 Example Grammars)

- **`SyntaxContext::open_node` / `SyntaxContext::close_node` (`OpenNode`)**: LIFO-verified explicit node framing handle for grammars whose node lifetime spans multiple helper functions (such as nested Markdown blockquotes), complementing closure-based `SyntaxContext::node`.
- **Sound Effective Damage (`LexerSession::lex_incremental`)**: Incremental lexing (`Stateless`, `Stateful`, and `Batch`) computes the exact minimal `DamageRange` covering both the text edit and any re-lexed tokens whose kind or span changed (e.g., stateful lexer mode shifts such as an unclosed code fence or block comment). Subtree reuse in `ReuseIndex` runs in O(1) per candidate using `token_count` while remaining sound for arbitrary stateful grammars.
- **Zero-Length Batch Tokens**: `Lexer::Batch` supports zero-length synthetic tokens (such as MoonBit automatic semicolon insertion) with exact UTF-16 offset advancement.
- **1-to-1 Projection Realignment**: `IdentityBaseline::realign` requires a unique 1-to-1 same-key overlap in Pass 2; ambiguous sibling reorders reallocate fresh IDs rather than guessing.
- **Parser Inspection Helpers**: `Parser::source_id()`, `ReactiveParser::source_id()`, and `ReactiveParser::current_snapshot()` provide synchronous read access for downstream attachments and diagnostic consumers.
