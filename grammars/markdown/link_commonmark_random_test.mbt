///|
/// Random inline documents that used to differ from CommonMark, with the output
/// of commonmark.js 0.31.2. Each one is followed by
/// `[r]: /u 'T'` and `[x]: /x`.
let commonmark_link_cases : ReadOnlyArray[(String, String)] = [
  ("p[r][", "<p>p<a href=\"/u\" title=\"T\">r</a>[</p>\n"),
  ("p][r][r", "<p>p]<a href=\"/u\" title=\"T\">r</a>[r</p>\n"),
  ("p][][[r]", "<p>p][][<a href=\"/u\" title=\"T\">r</a></p>\n"),
  ("p[![[x][[", "<p>p[![<a href=\"/x\">x</a>[[</p>\n"),
  ("p][r][[![", "<p>p]<a href=\"/u\" title=\"T\">r</a>[[![</p>\n"),
  (
    "p[[r][[[r]", "<p>p[<a href=\"/u\" title=\"T\">r</a>[[<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  ("p][][r[[x]", "<p>p][][r[<a href=\"/x\">x</a></p>\n"),
  ("p![aa][[[x]", "<p>p![aa][[<a href=\"/x\">x</a></p>\n"),
  (
    "p[x][[r][r]", "<p>p<a href=\"/x\">x</a>[<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  ("p]][r][[[]]", "<p>p]]<a href=\"/u\" title=\"T\">r</a>[[[]]</p>\n"),
  (
    "p[[r]][r]r[[", "<p>p[<a href=\"/u\" title=\"T\">r</a>]<a href=\"/u\" title=\"T\">r</a>r[[</p>\n",
  ),
  ("p][][[x]![ [", "<p>p][][<a href=\"/x\">x</a>![ [</p>\n"),
  ("pr[x][[][![[", "<p>pr<a href=\"/x\">x</a>[[][![[</p>\n"),
  ("p[][][![[[[r]", "<p>p[][][![[[<a href=\"/u\" title=\"T\">r</a></p>\n"),
  (
    "p][][r]r[x][r", "<p>p]<a href=\"/u\" title=\"T\"></a>r<a href=\"/x\">x</a>[r</p>\n",
  ),
  (
    "par[r ]][r][a", "<p>par<a href=\"/u\" title=\"T\">r </a>]<a href=\"/u\" title=\"T\">r</a>[a</p>\n",
  ),
  (
    "p[[r]a [r]][r]", "<p>p[<a href=\"/u\" title=\"T\">r</a>a <a href=\"/u\" title=\"T\">r</a>]<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p][][r[r][][r]", "<p>p][][r<a href=\"/u\" title=\"T\">r</a><a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "pa[r][ [x] ![a", "<p>pa<a href=\"/u\" title=\"T\">r</a>[ <a href=\"/x\">x</a> ![a</p>\n",
  ),
  (
    "p[[[x]][[x] ][ ", "<p>p[[<a href=\"/x\">x</a>][<a href=\"/x\">x</a> ][</p>\n",
  ),
  (
    "p[r]][[x]][r][[", "<p>p<a href=\"/u\" title=\"T\">r</a>][<a href=\"/x\">x</a>]<a href=\"/u\" title=\"T\">r</a>[[</p>\n",
  ),
  ("p][nope]a ][r][", "<p>p][nope]a ]<a href=\"/u\" title=\"T\">r</a>[</p>\n"),
  ("p ![][nope][[r][", "<p>p ![][nope][<a href=\"/u\" title=\"T\">r</a>[</p>\n"),
  (
    "p[[x][r][r][![[a", "<p>p[<a href=\"/u\" title=\"T\">x</a><a href=\"/u\" title=\"T\">r</a>[![[a</p>\n",
  ),
  (
    "p][[[[[r][]r][r]", "<p>p][[[[<a href=\"/u\" title=\"T\">r</a>r]<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p]]][r][ [x][r[[", "<p>p]]]<a href=\"/u\" title=\"T\">r</a>[ <a href=\"/x\">x</a>[r[[</p>\n",
  ),
  (
    "p[[[r][r]][r][x]]", "<p>p[[<a href=\"/u\" title=\"T\">r</a>]<a href=\"/x\">r</a>]</p>\n",
  ),
  (
    "p[r][[][r][[r]][]", "<p>p<a href=\"/u\" title=\"T\">r</a>[<a href=\"/u\" title=\"T\"></a>[<a href=\"/u\" title=\"T\">r</a>][]</p>\n",
  ),
  (
    "p][][r]![[r][[[r]", "<p>p]<a href=\"/u\" title=\"T\"></a>![<a href=\"/u\" title=\"T\">r</a>[[<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "pa[r[r]][[[![[r]r", "<p>pa[r<a href=\"/u\" title=\"T\">r</a>][[[![<a href=\"/u\" title=\"T\">r</a>r</p>\n",
  ),
  (
    "p[ [r[][][r] [[r][", "<p>p[ [r[]<a href=\"/u\" title=\"T\"></a> [<a href=\"/u\" title=\"T\">r</a>[</p>\n",
  ),
  (
    "p[r][][]][r]][r][a", "<p>p<a href=\"/u\" title=\"T\">r</a>[]]<a href=\"/u\" title=\"T\">r</a>]<a href=\"/u\" title=\"T\">r</a>[a</p>\n",
  ),
  (
    "p][]][r]![[r][[r]]", "<p>p][]]<a href=\"/u\" title=\"T\">r</a>![<a href=\"/u\" title=\"T\">r</a>[<a href=\"/u\" title=\"T\">r</a>]</p>\n",
  ),
  (
    "p]]r[x]][ ][][[r][", "<p>p]]r<a href=\"/x\">x</a>][ ][][<a href=\"/u\" title=\"T\">r</a>[</p>\n",
  ),
  (
    "p![[][r]![[x]a[r][r", "<p>p![<a href=\"/u\" title=\"T\"></a>![<a href=\"/x\">x</a>a<a href=\"/u\" title=\"T\">r</a>[r</p>\n",
  ),
  (
    "p[][r][x][]][]][r]]", "<p>p<a href=\"/u\" title=\"T\"></a><a href=\"/x\">x</a>][]]<a href=\"/u\" title=\"T\">r</a>]</p>\n",
  ),
  (
    "p][[x]a][[r]][r]][]", "<p>p][<a href=\"/x\">x</a>a][<a href=\"/u\" title=\"T\">r</a>]<a href=\"/u\" title=\"T\">r</a>][]</p>\n",
  ),
  (
    "p][r]][][r]][r][aa ", "<p>p]<a href=\"/u\" title=\"T\">r</a>]<a href=\"/u\" title=\"T\"></a>]<a href=\"/u\" title=\"T\">r</a>[aa</p>\n",
  ),
  ("p ][nope][]]r[x][[ [", "<p>p ][nope][]]r<a href=\"/x\">x</a>[[ [</p>\n"),
  (
    "p[][][r]r][][r]r[r][", "<p>p[]<a href=\"/u\" title=\"T\"></a>r]<a href=\"/u\" title=\"T\"></a>r<a href=\"/u\" title=\"T\">r</a>[</p>\n",
  ),
  (
    "p[x][[[r][x][][ r[x]", "<p>p<a href=\"/x\">x</a>[[<a href=\"/x\">r</a>[][ r<a href=\"/x\">x</a></p>\n",
  ),
  (
    "p][r] a][]![ ][[[[r]", "<p>p]<a href=\"/u\" title=\"T\">r</a> a][]![ ][[[<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p [r][[[x][r][x]]a][]", "<p>p <a href=\"/u\" title=\"T\">r</a>[[<a href=\"/u\" title=\"T\">x</a><a href=\"/x\">x</a>]a][]</p>\n",
  ),
  (
    "p[a[x] ![[][]][r][r][", "<p>p[a<a href=\"/x\">x</a> <img src=\"/u\" alt=\"[][]\" title=\"T\" /><a href=\"/u\" title=\"T\">r</a>[</p>\n",
  ),
  (
    "p[x]][r][[[][]![][x]r", "<p>p<a href=\"/x\">x</a>]<a href=\"/u\" title=\"T\">r</a>[[[][]<img src=\"/x\" alt=\"\" />r</p>\n",
  ),
  (
    "p][r]][x][[![][]]]![r", "<p>p]<a href=\"/u\" title=\"T\">r</a>]<a href=\"/x\">x</a>[[![][]]]![r</p>\n",
  ),
  (
    "p [r]][r][x]a]][r][![]", "<p>p <a href=\"/u\" title=\"T\">r</a>]<a href=\"/x\">r</a>a]]<a href=\"/u\" title=\"T\">r</a>[![]</p>\n",
  ),
  (
    "p[][r]a[x][[x][[r] [x]", "<p>p<a href=\"/u\" title=\"T\"></a>a<a href=\"/x\">x</a>[<a href=\"/x\">x</a>[<a href=\"/u\" title=\"T\">r</a> <a href=\"/x\">x</a></p>\n",
  ),
  (
    "p][][r][a [][[r]![][r]", "<p>p]<a href=\"/u\" title=\"T\"></a>[a [][<a href=\"/u\" title=\"T\">r</a><img src=\"/u\" alt=\"\" title=\"T\" /></p>\n",
  ),
  (
    "pa[x]][x][][nope][[[x]", "<p>pa<a href=\"/x\">x</a>]<a href=\"/x\">x</a>[nope][[<a href=\"/x\">x</a></p>\n",
  ),
  (
    "p[[][r]a[][nope][r[r]![", "<p>p[<a href=\"/u\" title=\"T\"></a>a[][nope][r<a href=\"/u\" title=\"T\">r</a>![</p>\n",
  ),
  (
    "p][][r]][nope]![[x][[x]", "<p>p]<a href=\"/u\" title=\"T\"></a>][nope]![<a href=\"/x\">x</a>[<a href=\"/x\">x</a></p>\n",
  ),
  (
    "pr][nope][[x]][nope]]]a", "<p>pr][nope][<a href=\"/x\">x</a>][nope]]]a</p>\n",
  ),
  (
    "p[r][x]r[x][r[r][x][x]][", "<p>p<a href=\"/x\">r</a>r<a href=\"/x\">x</a>[r<a href=\"/x\">r</a><a href=\"/x\">x</a>][</p>\n",
  ),
  (
    "p][r[x][[][nope]][][[r]r", "<p>p][r<a href=\"/x\">x</a>[[][nope]][][<a href=\"/u\" title=\"T\">r</a>r</p>\n",
  ),
  (
    "p[[[[[x][x][x] ][r]][][r]", "<p>p[[[[<a href=\"/x\">x</a><a href=\"/x\">x</a> ]<a href=\"/u\" title=\"T\">r</a>]<a href=\"/u\" title=\"T\"></a></p>\n",
  ),
  (
    "p][][[][nope]a![[x][[![![", "<p>p][][[][nope]a![<a href=\"/x\">x</a>[[![![</p>\n",
  ),
  (
    "pr[x]] ][nope][r][r][][r]", "<p>pr<a href=\"/x\">x</a>] ]<a href=\"/u\" title=\"T\">nope</a><a href=\"/u\" title=\"T\">r</a><a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p[x][a![][nope]![[r][][]][", "<p>p<a href=\"/x\">x</a>[a![][nope]![<a href=\"/u\" title=\"T\">r</a>[]][</p>\n",
  ),
  (
    "p]][][r][r]][r][x][x][[r]]", "<p>p]]<a href=\"/u\" title=\"T\"></a><a href=\"/u\" title=\"T\">r</a>]<a href=\"/x\">r</a><a href=\"/x\">x</a>[<a href=\"/u\" title=\"T\">r</a>]</p>\n",
  ),
  ("p [r][", "<p>p <a href=\"/u\" title=\"T\">r</a>[</p>\n"),
  ("p[r]([(", "<p>p<a href=\"/u\" title=\"T\">r</a>([(</p>\n"),
  ("p[\\[[r]]", "<p>p[[<a href=\"/u\" title=\"T\">r</a>]</p>\n"),
  ("p)[][](u)", "<p>p)[]<a href=\"u\"></a></p>\n"),
  ("p](u][[r]", "<p>p](u][<a href=\"/u\" title=\"T\">r</a></p>\n"),
  ("p\\![] [r][", "<p>p![] <a href=\"/u\" title=\"T\">r</a>[</p>\n"),
  (
    "p[](u)][r][", "<p>p<a href=\"u\"></a>]<a href=\"/u\" title=\"T\">r</a>[</p>\n",
  ),
  ("pa](u\\![[r]", "<p>pa](u![<a href=\"/u\" title=\"T\">r</a></p>\n"),
  ("p[r][([(](u[", "<p>p<a href=\"/u\" title=\"T\">r</a>[([(](u[</p>\n"),
  ("p (](u][r]\\\\(", "<p>p (](u]<a href=\"/u\" title=\"T\">r</a>\\(</p>\n"),
  (
    "p[[r][\\[\\([r]", "<p>p[<a href=\"/u\" title=\"T\">r</a>[[(<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  ("p](u](u)![[r]", "<p>p](u](u)![<a href=\"/u\" title=\"T\">r</a></p>\n"),
  (
    "p[[r][ (![](u)", "<p>p[<a href=\"/u\" title=\"T\">r</a>[ (<img src=\"u\" alt=\"\" /></p>\n",
  ),
  ("p] ](<a b)[r](", "<p>p] ](&lt;a b)<a href=\"/u\" title=\"T\">r</a>(</p>\n"),
  (
    "pa\\\\\\\\[r][[r][", "<p>pa\\\\<a href=\"/u\" title=\"T\">r</a>[<a href=\"/u\" title=\"T\">r</a>[</p>\n",
  ),
  (
    "p[r]( ](u \"t\") ", "<p>p<a href=\"/u\" title=\"T\">r</a>( ](u &quot;t&quot;)</p>\n",
  ),
  (
    "p](u)![](u)[r][", "<p>p](u)<img src=\"u\" alt=\"\" /><a href=\"/u\" title=\"T\">r</a>[</p>\n",
  ),
  (
    "p ](u\\](u](u[r]\\", "<p>p ](u](u](u<a href=\"/u\" title=\"T\">r</a>\\</p>\n",
  ),
  (
    "p[[ ][r]a([r](![", "<p>p[<a href=\"/u\" title=\"T\"> </a>a(<a href=\"/u\" title=\"T\">r</a>(![</p>\n",
  ),
  (
    "p](u \"t\")[r][[((", "<p>p](u &quot;t&quot;)<a href=\"/u\" title=\"T\">r</a>[[((</p>\n",
  ),
  (
    "p )](u)](u[](u[r]", "<p>p )](u)](u[](u<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  ("p[[](](u)()[](u)a", "<p>p<a href=\"u\">[](</a>()<a href=\"u\"></a>a</p>\n"),
  (
    "p](<a b)](u ![[r]", "<p>p](&lt;a b)](u ![<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p]](u \"t\")[r]([r]", "<p>p]](u &quot;t&quot;)<a href=\"/u\" title=\"T\">r</a>(<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p([r](\\[a](u](u)[\\", "<p>p(<a href=\"/u\" title=\"T\">r</a>([a](u](u)[\\</p>\n",
  ),
  (
    "p[r][)](u](u[r]a]]", "<p>p[r][)](u](u<a href=\"/u\" title=\"T\">r</a>a]]</p>\n",
  ),
  (
    "p](u)[[r](](u \"t\")", "<p>p](u)[<a href=\"/u\" title=\"T\">r</a>(](u &quot;t&quot;)</p>\n",
  ),
  (
    "p![(](u \"t\")[r][ [[", "<p>p<img src=\"u\" alt=\"(\" title=\"t\" /><a href=\"/u\" title=\"T\">r</a>[ [[</p>\n",
  ),
  (
    "p[](u \"t\")[r](aa(\\a", "<p>p<a href=\"u\" title=\"t\"></a><a href=\"/u\" title=\"T\">r</a>(aa(\\a</p>\n",
  ),
  (
    "p\\](<a b)](u[[r]]([", "<p>p](&lt;a b)](u[<a href=\"/u\" title=\"T\">r</a>]([</p>\n",
  ),
  (
    "p](u](<a b)\\[][r] \\", "<p>p](u](&lt;a b)[]<a href=\"/u\" title=\"T\">r</a> \\</p>\n",
  ),
  (
    "p![[![](u)[r]](u)[r]", "<p>p![[<img src=\"u\" alt=\"\" /><a href=\"/u\" title=\"T\">r</a>](u)<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p[[r]![(](u(](u[r][)", "<p>p[<a href=\"/u\" title=\"T\">r</a>![(](u(](u<a href=\"/u\" title=\"T\">r</a>[)</p>\n",
  ),
  ("p](<a b)[][](u))\\ ![", "<p>p](&lt;a b)[]<a href=\"u\"></a>)\\ ![</p>\n"),
  (
    "p]\\[r][r](a](u \"t\") ", "<p>p][r]<a href=\"/u\" title=\"T\">r</a>(a](u &quot;t&quot;)</p>\n",
  ),
  (
    "p(] a[r] a](<a b)[r](", "<p>p(] a<a href=\"/u\" title=\"T\">r</a> a](&lt;a b)<a href=\"/u\" title=\"T\">r</a>(</p>\n",
  ),
  (
    "p[[r]](u)][](<a b) [[", "<p>p[<a href=\"/u\" title=\"T\">r</a>](u)][](&lt;a b) [[</p>\n",
  ),
  (
    "p\\]](u \"t\") ](u)[r]([", "<p>p]](u &quot;t&quot;) ](u)<a href=\"/u\" title=\"T\">r</a>([</p>\n",
  ),
  (
    "p](u)]![](u[![a]![[r]", "<p>p](u)]![](u[![a]![<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p [(![a]](<a b)![](u)a", "<p>p [(![a]](&lt;a b)<img src=\"u\" alt=\"\" />a</p>\n",
  ),
  (
    "p[[](<a b)](u)](<a b)[", "<p>p<a href=\"u\">[](&lt;a b)</a>](&lt;a b)[</p>\n",
  ),
  (
    "p\\ [[r]][r]](<a b)(![)", "<p>p\\ [<a href=\"/u\" title=\"T\">r</a>]<a href=\"/u\" title=\"T\">r</a>](&lt;a b)(![)</p>\n",
  ),
  (
    "p](u(])[![](u)](u)[r](", "<p>p](u(])<a href=\"u\"><img src=\"u\" alt=\"\" /></a><a href=\"/u\" title=\"T\">r</a>(</p>\n",
  ),
  (
    "p (](u)[](](u \"t\")[[r][", "<p>p (](u)[](](u &quot;t&quot;)[<a href=\"/u\" title=\"T\">r</a>[</p>\n",
  ),
  (
    "p[ [[[[r]](<a b)[[(](u)", "<p>p[ [[[<a href=\"/u\" title=\"T\">r</a>](&lt;a b)[<a href=\"u\">(</a></p>\n",
  ),
  (
    "p\\[)![\\a](u[r]](<a b)a]", "<p>p[)![\\a](u<a href=\"/u\" title=\"T\">r</a>](&lt;a b)a]</p>\n",
  ),
  (
    "p](u([r][![[)[](u \"t\")[", "<p>p](u(<a href=\"/u\" title=\"T\">r</a>[![[)<a href=\"u\" title=\"t\"></a>[</p>\n",
  ),
  (
    "p]]](u)[\\](<a b)](u[)(]", "<p>p]]](u)<a href=\"u%5B\">](&lt;a b)</a>(]</p>\n",
  ),
  (
    "p([r][r]\\]![][[]](u \"t\")", "<p>p(<a href=\"/u\" title=\"T\">r</a>]![]<a href=\"u\" title=\"t\">[]</a></p>\n",
  ),
  (
    "p[r]](u)[[](u[r]](u \"t\")", "<p>p<a href=\"/u\" title=\"T\">r</a>](u)[[](u<a href=\"/u\" title=\"T\">r</a>](u &quot;t&quot;)</p>\n",
  ),
  (
    "p](<a b)a![[[]aa](u)](u)", "<p>p](&lt;a b)a<img src=\"u\" alt=\"[]aa\" /></p>\n",
  ),
  (
    "p](u](u \"t\")a](u \"t\")[r]", "<p>p](u](u &quot;t&quot;)a](u &quot;t&quot;)<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p(\\![[r]](u \"t\")](u \"t\")a", "<p>p(![<a href=\"/u\" title=\"T\">r</a>](u &quot;t&quot;)](u &quot;t&quot;)a</p>\n",
  ),
  (
    "p[r][r][](u)](u)](u \"t\"))", "<p>p<a href=\"/u\" title=\"T\">r</a><a href=\"u\"></a>](u)](u &quot;t&quot;))</p>\n",
  ),
  (
    "p](<a b)](u \"t\")[](u))[r]", "<p>p](&lt;a b)](u &quot;t&quot;)<a href=\"u\"></a>)<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p](u](u \"t\")[r]![](u \"t\")", "<p>p](u](u &quot;t&quot;)<a href=\"/u\" title=\"T\">r</a><img src=\"u\" alt=\"\" title=\"t\" /></p>\n",
  ),
  (
    "p![]](<a b)  ( [](u \"t\")\\]", "<p>p![]](&lt;a b)  ( <a href=\"u\" title=\"t\"></a>]</p>\n",
  ),
  (
    "p\\)](u ](u \"t\")[r]](u \"t\")", "<p>p)](u ](u &quot;t&quot;)<a href=\"/u\" title=\"T\">r</a>](u &quot;t&quot;)</p>\n",
  ),
  (
    "p](u \"t\")[[](u[](u)](<a b)", "<p>p](u &quot;t&quot;)[[](u<a href=\"u\"></a>](&lt;a b)</p>\n",
  ),
  (
    "pa[r][[](u \"t\")[](u\\](u)a[", "<p>pa<a href=\"/u\" title=\"T\">r</a>[<a href=\"u\" title=\"t\"></a>[](u](u)a[</p>\n",
  ),
  ("p*[x][", "<p>p*<a href=\"/x\">x</a>[</p>\n"),
  ("p[x][[_", "<p>p<a href=\"/x\">x</a>[[_</p>\n"),
  ("p][r][`*", "<p>p]<a href=\"/u\" title=\"T\">r</a>[`*</p>\n"),
  ("p[x][![**", "<p>p<a href=\"/x\">x</a>[![**</p>\n"),
  ("p*[[x][[x]", "<p>p*[<a href=\"/x\">x</a>[<a href=\"/x\">x</a></p>\n"),
  (
    "p][r]][r][", "<p>p]<a href=\"/u\" title=\"T\">r</a>]<a href=\"/u\" title=\"T\">r</a>[</p>\n",
  ),
  ("p[*[x]](u)[", "<p>p[*<a href=\"/x\">x</a>](u)[</p>\n"),
  ("p_**[x][[x]", "<p>p_**<a href=\"/x\">x</a>[<a href=\"/x\">x</a></p>\n"),
  ("p[x]*_**[x][", "<p>p<a href=\"/x\">x</a>*_**<a href=\"/x\">x</a>[</p>\n"),
  ("p**_][r][ **a", "<p>p**_]<a href=\"/u\" title=\"T\">r</a>[ **a</p>\n"),
  ("p][nope][](u)", "<p>p][nope]<a href=\"u\"></a></p>\n"),
  ("p<b t=\"]\">[x][", "<p>p<b t=\"]\"><a href=\"/x\">x</a>[</p>\n"),
  ("p](u)[x][[x]_ ", "<p>p](u)<a href=\"/x\">x</a>[<a href=\"/x\">x</a>_</p>\n"),
  ("p`_![[x]_][r]*", "<p>p`_<img src=\"/u\" alt=\"x_\" title=\"T\" />*</p>\n"),
  ("p[<b t=\"]\">](u)", "<p>p<a href=\"u\"><b t=\"]\"></a></p>\n"),
  ("p][nope]][r][a ", "<p>p][nope]]<a href=\"/u\" title=\"T\">r</a>[a</p>\n"),
  ("p![![`_a][nope]_", "<p>p![![`<em>a][nope]</em></p>\n"),
  (
    "p[![][r][x][](u)", "<p>p[<img src=\"/u\" alt=\"\" title=\"T\" /><a href=\"/x\">x</a>(u)</p>\n",
  ),
  (
    "p][r][[x]][nope]", "<p>p]<a href=\"/u\" title=\"T\">r</a>[<a href=\"/x\">x</a>][nope]</p>\n",
  ),
  ("p ![][<b t=\"]\">![", "<p>p ![][<b t=\"]\">![</p>\n"),
  ("p*[a<b t=\"]\">](u)", "<p>p*<a href=\"u\">a<b t=\"]\"></a></p>\n"),
  (
    "p](u)[x]aa[]][r][", "<p>p](u)<a href=\"/x\">x</a>aa[]]<a href=\"/u\" title=\"T\">r</a>[</p>\n",
  ),
  (
    "p___]![[x][![](u)", "<p>p___]![<a href=\"/x\">x</a>[<img src=\"u\" alt=\"\" /></p>\n",
  ),
  (
    "p* *[` [x]_**][r] ", "<p>p* *[` <a href=\"/x\">x</a>_**]<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p[[<b t=\"]\">*][r] ", "<p>p[<a href=\"/u\" title=\"T\"><b t=\"]\">*</a></p>\n",
  ),
  (
    "p](u)[a[x][x]][r][", "<p>p](u)[a<a href=\"/x\">x</a>]<a href=\"/u\" title=\"T\">r</a>[</p>\n",
  ),
  (
    "p_[ `[x] ][r] *[![", "<p>p_[ `<a href=\"/x\">x</a> ]<a href=\"/u\" title=\"T\">r</a> *[![</p>\n",
  ),
  (
    "p** ![ ][nope]_][r]", "<p>p** ![ ][nope]_]<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p[][nope]*`][r][[x]", "<p>p[][nope]*`]<a href=\"/u\" title=\"T\">r</a>[<a href=\"/x\">x</a></p>\n",
  ),
  (
    "p](u)[][r]](u)*[x][", "<p>p](u)<a href=\"/u\" title=\"T\"></a>](u)*<a href=\"/x\">x</a>[</p>\n",
  ),
  (
    "p_][nope]][r][*[x][", "<p>p_][nope]]<a href=\"/u\" title=\"T\">r</a>[*<a href=\"/x\">x</a>[</p>\n",
  ),
  (
    "p![*][nope]*]`][][r]", "<p>p![<em>][nope]</em>]`]<a href=\"/u\" title=\"T\"></a></p>\n",
  ),
  (
    "p[***]][nope]][r][*`", "<p>p[**<em>]][nope]]<a href=\"/u\" title=\"T\">r</a>[</em>`</p>\n",
  ),
  ("p[x][**<b t=\"]\">![[a", "<p>p[x][**<b t=\"]\">![[a</p>\n"),
  ("p` [*[<b t=\"]\">_](u)", "<p>p` [*<a href=\"u\"><b t=\"]\">_</a></p>\n"),
  (
    "p![]a_![**](u)][r][ *", "<p>p![]a_<img src=\"u\" alt=\"**\" />]<a href=\"/u\" title=\"T\">r</a>[ *</p>\n",
  ),
  (
    "p[[x]<b t=\"]\">][r]`![", "<p>p[<a href=\"/x\">x</a><b t=\"]\">]<a href=\"/u\" title=\"T\">r</a>`![</p>\n",
  ),
  ("p][nope]![[[[x]**](u)", "<p>p][nope]![[[<a href=\"/x\">x</a>**](u)</p>\n"),
  (
    "p_`<b t=\"]\">*![[ [x][", "<p>p_`<b t=\"]\">*![[ <a href=\"/x\">x</a>[</p>\n",
  ),
  (
    "p**[x]`]![][nope]**[x]", "<p>p**<a href=\"/x\">x</a>`]![][nope]**<a href=\"/x\">x</a></p>\n",
  ),
  (
    "p[[ _<b t=\"]\">![]][[x]", "<p>p[[ _<b t=\"]\">![]][<a href=\"/x\">x</a></p>\n",
  ),
  (
    "p][nope]][r][`[x]a** a", "<p>p][nope]]<a href=\"/u\" title=\"T\">r</a>[`<a href=\"/x\">x</a>a** a</p>\n",
  ),
  ("p`![[<b t=\"]\">*](u)**[", "<p>p`![<a href=\"u\"><b t=\"]\">*</a>**[</p>\n"),
  (
    "p![[[x]](u)][r]a[*[x]**", "<p>p<img src=\"/u\" alt=\"[x](u)\" title=\"T\" />a[*<a href=\"/x\">x</a>**</p>\n",
  ),
  (
    "p[]]_[<b t=\"]\">*](u)[![", "<p>p[]]_<a href=\"u\"><b t=\"]\">*</a>[![</p>\n",
  ),
  ("p][r][_<b t=\"]\">![_[[**", "<p>p][r][<em><b t=\"]\">![</em>[[**</p>\n"),
  (
    "p`_][nope]*]]**][r][[x]", "<p>p`_][nope]*]]**]<a href=\"/u\" title=\"T\">r</a>[<a href=\"/x\">x</a></p>\n",
  ),
  (
    "p**![_*][nope]](u)](u)*_", "<p>p**![<em><em>][nope]](u)](u)</em></em></p>\n",
  ),
  (
    "p[<b t=\"]\">a ](u)a *][r]", "<p>p<a href=\"u\"><b t=\"]\">a </a>a *]<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p](u)]][r][a*[x] ][nope]", "<p>p](u)]]<a href=\"/u\" title=\"T\">r</a>[a*<a href=\"/x\">x</a> ][nope]</p>\n",
  ),
  (
    "p]][r]_ ][r][`[x]][nope]", "<p>p]]<a href=\"/u\" title=\"T\">r</a>_ ]<a href=\"/u\" title=\"T\">r</a>[`<a href=\"/x\">x</a>][nope]</p>\n",
  ),
  (
    "p ][r]][nope]][x][`*[x]` ", "<p>p ]<a href=\"/u\" title=\"T\">r</a>][nope]]<a href=\"/x\">x</a>[<code>*[x]</code></p>\n",
  ),
  (
    "p[x][x]**][nope][** `_**]", "<p>p<a href=\"/x\">x</a><strong>][nope][</strong> `_**]</p>\n",
  ),
  (
    "p][nope]][r][x][<b t=\"]\">", "<p>p][nope]]<a href=\"/x\">r</a>[<b t=\"]\"></p>\n",
  ),
  (
    "p`[*[x]][nope]**[x]_][r]*", "<p>p`[<em><a href=\"/x\">x</a>][nope]**<a href=\"/x\">x</a>_]<a href=\"/u\" title=\"T\">r</a></em></p>\n",
  ),
  (
    "p*[<b t=\"]\">[x][x]_ ][r]*[", "<p>p*[<b t=\"]\"><a href=\"/x\">x</a>_ ]<a href=\"/u\" title=\"T\">r</a>*[</p>\n",
  ),
  (
    "p[](u)[x][[x] _[x][](u)[x]", "<p>p<a href=\"u\"></a><a href=\"/x\">x</a>[<a href=\"/x\">x</a> _<a href=\"/x\">x</a>(u)<a href=\"/x\">x</a></p>\n",
  ),
  (
    "p[x]a[<b t=\"]\">](u)](u)]**", "<p>p<a href=\"/x\">x</a>a<a href=\"u\"><b t=\"]\"></a>](u)]**</p>\n",
  ),
  (
    "p][nope][](u)*![ <b t=\"]\">", "<p>p][nope]<a href=\"u\"></a>*![ <b t=\"]\"></p>\n",
  ),
  (
    "p_[[<b t=\"]\">][nope]](u)_]", "<p>p_<a href=\"u\">[<b t=\"]\">][nope]</a>_]</p>\n",
  ),
  ("p*[x][", "<p>p*<a href=\"/x\">x</a>[</p>\n"),
  ("p][r][\\", "<p>p]<a href=\"/u\" title=\"T\">r</a>[\\</p>\n"),
  ("p][\\[[x]", "<p>p][[<a href=\"/x\">x</a></p>\n"),
  ("p*\n- [x][", "<p>p*</p>\n<ul>\n<li><a href=\"/x\">x</a>[</li>\n</ul>\n"),
  (
    "p][r][\n> ", "<p>p]<a href=\"/u\" title=\"T\">r</a>[</p>\n<blockquote>\n</blockquote>\n",
  ),
  ("p[x][\n- [a", "<p>p<a href=\"/x\">x</a>[</p>\n<ul>\n<li>[a</li>\n</ul>\n"),
  (
    "p][r]][r][", "<p>p]<a href=\"/u\" title=\"T\">r</a>]<a href=\"/u\" title=\"T\">r</a>[</p>\n",
  ),
  ("p*]\n- \\[[x]", "<p>p*]</p>\n<ul>\n<li>[<a href=\"/x\">x</a></li>\n</ul>\n"),
  ("p](u)\\][r][", "<p>p](u)]<a href=\"/u\" title=\"T\">r</a>[</p>\n"),
  ("p  \n  \n][r][", "<p>p</p>\n<p>]<a href=\"/u\" title=\"T\">r</a>[</p>\n"),
  (
    "p[x][[x]\n\n- ", "<p>p<a href=\"/x\">x</a>[<a href=\"/x\">x</a></p>\n<ul>\n<li></li>\n</ul>\n",
  ),
  (
    "p][r][\n[a\n> ", "<p>p]<a href=\"/u\" title=\"T\">r</a>[\n[a</p>\n<blockquote>\n</blockquote>\n",
  ),
  (
    "p\na*][r][[x]\n", "<p>p\na*]<a href=\"/u\" title=\"T\">r</a>[<a href=\"/x\">x</a></p>\n",
  ),
  (
    "p[x][  \n*\n> `", "<p>p<a href=\"/x\">x</a>[<br />\n*</p>\n<blockquote>\n<p>`</p>\n</blockquote>\n",
  ),
  ("p\n\na[x][\n*](u)", "<p>p</p>\n<p>a[x]<a href=\"u\">\n*</a></p>\n"),
  ("p&amp;][r][\n- ", "<h2>p&amp;]<a href=\"/u\" title=\"T\">r</a>[</h2>\n"),
  (
    "p\\\n- [x]\n][r]\\", "<p>p\\</p>\n<ul>\n<li><a href=\"/x\">x</a>\n]<a href=\"/u\" title=\"T\">r</a>\\</li>\n</ul>\n",
  ),
  (
    "p\n- \n&amp;][r][", "<h2>p</h2>\n<p>&amp;]<a href=\"/u\" title=\"T\">r</a>[</p>\n",
  ),
  (
    "p[&amp;[x]][r]*", "<p>p[&amp;<a href=\"/x\">x</a>]<a href=\"/u\" title=\"T\">r</a>*</p>\n",
  ),
  (
    "p][r][`\\a&amp;\\", "<p>p]<a href=\"/u\" title=\"T\">r</a>[`\\a&amp;\\</p>\n",
  ),
  (
    "p\n- a[[\\][r]][r]", "<p>p</p>\n<ul>\n<li>a[[]<a href=\"/u\" title=\"T\">r</a>]<a href=\"/u\" title=\"T\">r</a></li>\n</ul>\n",
  ),
  ("p*[\\  \n\n  \n][x][", "<p>p*[\\</p>\n<p>]<a href=\"/x\">x</a>[</p>\n"),
  (
    "p[x]][r]](u)[x][", "<p>p<a href=\"/x\">x</a>]<a href=\"/u\" title=\"T\">r</a>](u)<a href=\"/x\">x</a>[</p>\n",
  ),
  (
    "p]][r][a[x]*\\  \n", "<p>p]]<a href=\"/u\" title=\"T\">r</a>[a<a href=\"/x\">x</a>*\\</p>\n",
  ),
  (
    "p  \n  \n[[](u)][r]", "<p>p</p>\n<p>[<a href=\"u\"></a>]<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p[`  \n](u)\n> [x][", "<p>p<a href=\"u\">`<br />\n</a></p>\n<blockquote>\n<p><a href=\"/x\">x</a>[</p>\n</blockquote>\n",
  ),
  (
    "p](u)\n- [][r][x][", "<p>p](u)</p>\n<ul>\n<li><a href=\"/u\" title=\"T\"></a><a href=\"/x\">x</a>[</li>\n</ul>\n",
  ),
  ("pa](u)[[x][\\&amp;", "<p>pa](u)[<a href=\"/x\">x</a>[&amp;amp;</p>\n"),
  (
    "p\n[x][[](u)][r][x]", "<p>p\n<a href=\"/x\">x</a>[<a href=\"u\"></a>]<a href=\"/x\">r</a></p>\n",
  ),
  (
    "p[[[x]](u)\n- a\n[x]", "<p>p[[<a href=\"/x\">x</a>](u)</p>\n<ul>\n<li>a\n<a href=\"/x\">x</a></li>\n</ul>\n",
  ),
  (
    "p\\\na\n- [x]\n`a](u)\\", "<p>p<br />\na</p>\n<ul>\n<li><a href=\"/x\">x</a>\n`a](u)\\</li>\n</ul>\n",
  ),
  (
    "p`[[x]](u)  \na\n\n- ", "<p>p`[<a href=\"/x\">x</a>](u)<br />\na</p>\n<ul>\n<li></li>\n</ul>\n",
  ),
  (
    "p\n[`][r]\n- [`\n[x][\\", "<p>p\n<a href=\"/u\" title=\"T\">`</a></p>\n<ul>\n<li>[`\n<a href=\"/x\">x</a>[\\</li>\n</ul>\n",
  ),
  (
    "p[x]&amp;\n- [[x][`*", "<p>p<a href=\"/x\">x</a>&amp;</p>\n<ul>\n<li>[<a href=\"/x\">x</a>[`*</li>\n</ul>\n",
  ),
  (
    "p]&amp;[\\][r]][r]`\n", "<p>p]&amp;[]<a href=\"/u\" title=\"T\">r</a>]<a href=\"/u\" title=\"T\">r</a>`</p>\n",
  ),
  (
    "pa]\n- [[x]](u)\n> a\\", "<p>pa]</p>\n<ul>\n<li>[<a href=\"/x\">x</a>](u)</li>\n</ul>\n<blockquote>\n<p>a\\</p>\n</blockquote>\n",
  ),
  (
    "p  \n  \n[\\][r]](u)  \n", "<p>p</p>\n<p>[]<a href=\"/u\" title=\"T\">r</a>](u)</p>\n",
  ),
  (
    "p[x]\n&amp;[\\][r]][r]", "<p>p<a href=\"/x\">x</a>\n&amp;[]<a href=\"/u\" title=\"T\">r</a>]<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p](u)\n\n- \\[\\][r]\n> ]", "<p>p](u)</p>\n<ul>\n<li>[]<a href=\"/u\" title=\"T\">r</a></li>\n</ul>\n<blockquote>\n<p>]</p>\n</blockquote>\n",
  ),
  (
    "p`]`\\[\na\n- ][r]][r][", "<p>p<code>]</code>[\na</p>\n<ul>\n<li>]<a href=\"/u\" title=\"T\">r</a>]<a href=\"/u\" title=\"T\">r</a>[</li>\n</ul>\n",
  ),
  (
    "p  \n][r]a  \n](u)][r][", "<p>p<br />\n]<a href=\"/u\" title=\"T\">r</a>a<br />\n](u)]<a href=\"/u\" title=\"T\">r</a>[</p>\n",
  ),
  (
    "p[[x]][r]\\\\\n[\n\n- ][r]", "<p>p[<a href=\"/x\">x</a>]<a href=\"/u\" title=\"T\">r</a>\\\n[</p>\n<ul>\n<li>]<a href=\"/u\" title=\"T\">r</a></li>\n</ul>\n",
  ),
  (
    "p][\\][r]](u)\n> [*[x]*", "<p>p][]<a href=\"/u\" title=\"T\">r</a>](u)</p>\n<blockquote>\n<p>[<em><a href=\"/x\">x</a></em></p>\n</blockquote>\n",
  ),
  (
    "p\n[x][\n> []](u)[x]  \n`", "<p>p\n<a href=\"/x\">x</a>[</p>\n<blockquote>\n<p>[]](u)<a href=\"/x\">x</a><br />\n`</p>\n</blockquote>\n",
  ),
  (
    "p[[x]](u)\\a][r][x]](u)", "<p>p[<a href=\"/x\">x</a>](u)\\a]<a href=\"/x\">r</a>](u)</p>\n",
  ),
  (
    "p\\][r][x][\n\\]a](u)\n> \\", "<p>p]<a href=\"/x\">r</a><a href=\"u\">\n]a</a></p>\n<blockquote>\n<p>\\</p>\n</blockquote>\n",
  ),
  (
    "p\n\n> \\][r][  \n&amp;[\n> ", "<p>p</p>\n<blockquote>\n<p>]<a href=\"/u\" title=\"T\">r</a>[<br />\n&amp;[</p>\n</blockquote>\n",
  ),
  (
    "p  \n  \n*[\n> a[x][[&amp;", "<p>p</p>\n<p>*[</p>\n<blockquote>\n<p>a<a href=\"/x\">x</a>[[&amp;</p>\n</blockquote>\n",
  ),
  (
    "p[x]  \n]a[\n][r][  \n](u)", "<p>p<a href=\"/x\">x</a><br />\n]a<a href=\"/u\" title=\"T\">\n</a><a href=\"u\"><br />\n</a></p>\n",
  ),
  (
    "p][r][[`[x]\\[\\`][r]][r]", "<p>p]<a href=\"/u\" title=\"T\">r</a>[<a href=\"/u\" title=\"T\"><code>[x]\\[\\</code></a>]<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p\n>   \n\\*&amp;a[x]\\[a[x]", "<p>p</p>\n<blockquote>\n</blockquote>\n<p>*&amp;a<a href=\"/x\">x</a>[a<a href=\"/x\">x</a></p>\n",
  ),
  (
    "p*][r][x]a\n  \n][r][`[[x]", "<p>p*]<a href=\"/x\">r</a>a</p>\n<p>]<a href=\"/u\" title=\"T\">r</a>[`[<a href=\"/x\">x</a></p>\n",
  ),
  (
    "p](u)\n``][r][  \n\n- a\n> [", "<p>p](u)\n``]<a href=\"/u\" title=\"T\">r</a>[</p>\n<ul>\n<li>a</li>\n</ul>\n<blockquote>\n<p>[</p>\n</blockquote>\n",
  ),
  (
    "pa  \n[  \n][][r]\n> \n-   \n", "<p>pa<br />\n[<br />\n]<a href=\"/u\" title=\"T\"></a></p>\n<blockquote>\n</blockquote>\n<ul>\n<li></li>\n</ul>\n",
  ),
  (
    "p&amp;](u)]\\\n> [[x]\n](u)\n", "<p>p&amp;](u)]\\</p>\n<blockquote>\n<p>[<a href=\"/x\">x</a>\n](u)</p>\n</blockquote>\n",
  ),
  (
    "p[x]]\n-   \n][r][&amp;](u)", "<h2>p<a href=\"/x\">x</a>]</h2>\n<p>][r]<a href=\"u\">&amp;</a></p>\n",
  ),
  (
    "p][r][\n> \\[x]\\\n][r]\n- \n> ", "<p>p]<a href=\"/u\" title=\"T\">r</a>[</p>\n<blockquote>\n<p>[x]<br />\n]<a href=\"/u\" title=\"T\">r</a></p>\n</blockquote>\n<ul>\n<li></li>\n</ul>\n<blockquote>\n</blockquote>\n",
  ),
  (
    "paa\\[[x]\\][r]a](u)[x]][r]", "<p>paa[<a href=\"/x\">x</a>]<a href=\"/u\" title=\"T\">r</a>a](u)<a href=\"/x\">x</a>]<a href=\"/u\" title=\"T\">r</a></p>\n",
  ),
  (
    "p  \n\n> \\][r]]][r][\n> &amp;", "<p>p</p>\n<blockquote>\n<p>]<a href=\"/u\" title=\"T\">r</a>]]<a href=\"/u\" title=\"T\">r</a>[\n&amp;</p>\n</blockquote>\n",
  ),
  (
    "p`&amp;]](u)[x]  \n\n- ][r][", "<p>p`&amp;]](u)<a href=\"/x\">x</a></p>\n<ul>\n<li>]<a href=\"/u\" title=\"T\">r</a>[</li>\n</ul>\n",
  ),
]

///|
test "random links and brackets render like commonmark.js" {
  for case in commonmark_link_cases {
    let (source, html) = case
    let document = @markdown.parse(source + "\n\n[r]: /u 'T'\n[x]: /x\n")
    assert_eq(document.html_checked(Passthrough), html, msg=source.escape())
  }
}
