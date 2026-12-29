# ADR 0001: one resource contract for every layer

Status: experiment, on the `next` branch of every repository. Baseline: tag `v1.0.0`.

## Problem

Adding one resource kind (registry, structs, syscalls, ...) costs 23 hand edits in 6 repositories,
because every layer names every label and relationship by hand. Cost grows as
kinds × layers × OS families.

## Decision

A resource is described once, as data (a **manifest**). Every layer is generic over it.

**Acceptance test of the whole experiment:** a resource kind that no read-side code names (the toy
`ini` extractor of the fixture corpus) can be extracted, stored, diffed, browsed and searched through
the API and the UI. Adding it touched one file.

## The shape

Everything that is stored is a node with a `hash`, reached through edges that carry a `name`:

```
(parent {hash}) -[:REL {name}]-> (child {hash, ...props})
```

That is already true of the corpus (filesystem, registry, structs, symbols), and it is all that
`oswatcher.diffTreesRecursive` needs. Labels and relationship types stay as they are: **no existing
node is rewritten**. The manifest only says which labels and relationship types exist.

Not covered by manifests: the time axis (`Branch`, `Commit`, `TRACKS_COMMIT`, `HAS_PREVIOUS`), which
is fixed. Two things in existing graphs are rewritten once by `runner migrate` so that one model
covers everything: a `MimeType` gets a hash and its edge a name, and the 3,651 registry value types
stored as integers become strings.

## Manifest

One JSON document per extractor, stored in the graph as `(:Manifest {name, version, json})` with a
unique constraint on `name`. The read side loads all of them at start and never names a label itself.

```json
{
  "name": "winreg",
  "version": 1,
  "kinds": {
    "WinRegKey":   {"props": {}},
    "WinRegValue": {"props": {"type": {"type": "string"}, "value": {"type": "string"}}}
  },
  "edges": [
    {"from": "Blob",      "rel": "HAS_WINREG", "to": "WinRegKey", "display": "tree", "title": "Registry"},
    {"from": "WinRegKey", "rel": "HAS_CHILD",  "to": "WinRegKey"},
    {"from": "WinRegKey", "rel": "HAS_CHILD",  "to": "WinRegValue"}
  ]
}
```

- `kinds`: node label → stored properties. Property spec: `type` is `string` or `int`; optional
  `format` is `hex`, `json`, `flag`, `path` or `sibling` (a display hint only). A `flag` is an `int` that is 0 or 1, shown in words;
  a node without the property has no value, which is not the same as 0. A `path` is the one of a file of the same commit, and
  a `sibling` the name of an item next to this one: readers make a link of both. Optional `refs` say what the
  property [refers to](#references).
- `edges`: every allowed `(from) -[rel]-> (to)`. A kind with an outgoing edge is a container.
- An edge whose `from` is not a kind of the same manifest is an **entry point**: it attaches the
  resource to a node owned by someone else: a `Blob`, or the root `Tree` of a commit for a fact about
  its whole filesystem ([rules](#entry-points-on-the-root-directory)). Entry points carry `display`
  (`tree`, `table`, or the name of a custom renderer such as `struct`) and a `title`.
- An entry point can have an `identity`: the properties that make two items the same one, when the name of their file changes with
  their version (`"identity": ["name", "architecture", "language", "public_key_token"]`). Timeline, history and heatmap then look for the
  item in the whole directory of its file, and not only under the name of one version. A commit can have several versions side by
  side: they show the highest one, by the other properties in the order of the manifest, and name the others. A commit that was
  not [fully analyzed](#run-record) tells nothing: it can have a newer version that nobody read.
- An entry point without `display` is an **attribute** of the node it attaches to (a MIME type): it
  is shown on that node and never listed as a browsable resource.
- Rules every reader enforces: a pair of kinds is linked by at most one relationship type; an
  entry-point relationship type belongs to one manifest; at most one entry point starts at `Commit`.

The manifests of the existing corpus are in [`manifests/`](manifests/). They are normative: the code
that owns a manifest must emit exactly that JSON (key order aside).

### References

Some facts about a node change while the node does not: a boot image is signed once, and revoked years later. Such a
fact is never stored on the node. The other side is a resource too (the revocation list), captured with its own dates,
and a property says how to find it:

```json
"level": {"type": "string", "refs": [{"kind": "RevokedSbat", "prop": "level", "title": "Revoked"}]}
```

- A reference leads to the nodes of `kind`, of any manifest, whose property `prop` has **the same value**. There is no
  other comparison: a rule such as "any generation before 4" is one node per refused generation (`grub,1`, `grub,2`,
  `grub,3`), written by the extractor of the list. The security versions of the Windows boot manager are the same.
- **Where it is dated.** The other side can also have copies: Windows ships the lists of Secure Boot, and a build that has one says
  nothing about when it was published, nor whether it still holds. An optional `branches`, the start of the names of some branches
  (`"branches": "revocations/"`), says which commits count: only they give the first and the last date, and only their last commits
  tell whether the reference is current. Without it, every branch counts.
- **What it means.** The nodes of one kind can say opposite things, as the rules of a policy that deny and the ones that allow. An
  optional `where` keeps the ones that also have some values (`"where": {"action": "deny"}`), so each meaning is a reference of its own,
  with its title and its dates. `"tone": "neutral"` is for the ones that are not a warning.
- A node can be named in more than one way: a list has the SHA-256 of a certificate, another one only its SHA-1. It then has
  one property with a reference for each.
- Readers show the `title` with the first commit that has such a node ("Revoked since 2020-07-29, `dbx-20200729`"), and
  tell when no branch has it any more in its last commit: a list can drop an entry.
- A reference to a kind that no manifest describes leads to nothing.

## Write side (Python, in `neogit.resource`)

```python
@frozen
class Item:
    kind: str                          # node label
    name: str                          # edge name from its parent (or from the source blob)
    props: Mapping[str, str | int] = {}   # stored on the node
    content: str | bytes = b""         # hashed but not stored (e.g. a full value stored truncated)
    children: Iterable["Item"] = ()    # may be a generator, consumed once

class Source(Protocol):                # the blob being extracted
    hash: str
    path: PurePosixPath                # where the commit walk found it
    def local_path(self) -> ContextManager[Path]: ...   # lazy download from object storage

class Extractor(Protocol):
    manifest: Manifest
    select: Select                     # paths (case-insensitive globs) and/or MIME types
    def extract(self, src: Source) -> Iterable[Item]: ...   # top-level items, attached to the blob

class TreeExtractor(Protocol):         # what several files tell together, about the whole system
    manifest: Manifest                 # its entry points are on the Tree
    select: Select                     # paths only
    def extract_tree(self, files: Sequence[Source]) -> Iterable[Item]: ...   # attached to the root Tree
```

- An extractor has **no database access**. Tests call `extract` on a file and compare items.
- A `TreeExtractor` computes the effective state of a system, that no file has: the modules that can be loaded once the
  rules of modprobe are applied, a service with its drop-ins, who can call a D-Bus name after all the policies. It is done
  when writing and not by the readers, so that census, diff, timeline and matrix work on it like on anything else.
- `extract` raises `Unavailable` when an external input can never be had (no PDB on the symbol
  server). Any other exception is a failure to retry.
- Trees can be huge (a SOFTWARE hive has millions of keys): children are consumed lazily, hashed
  post-order, and only the direct children of open containers stay in memory.

One generic **persister** turns the item stream into rows `(parent kind, parent hash, rel, name, child
kind, child hash, child props)` and writes them in batches, one `UNWIND ... MERGE` per
`(parent kind, rel, child kind)`. Labels and relationship types come from the manifest only. Nodes
are written before the edges that reference them, so an interrupted run never leaves a node without
its properties. Rows are idempotent, so batches need no shared transaction; the entry-point edges and
the run record are written last, in one transaction, which makes an extraction atomic for readers.
Extracting a blob again (a version bump, `--force`) replaces its previous entry-point edges.

One generic **runner**: for a commit, walk the tree once, give each extractor the blobs its `select`
matches, skip the recorded ones, extract, persist, record.

### Run record

Per source node and extractor, as a property on the source node:

```
(b:Blob).extracted_<extractor name> = <manifest version>      // done
(b:Blob).extracted_<extractor name> = -<manifest version>     // Unavailable, do not retry
```

- A blob shared by 30 builds is extracted once.
- Bumping the version re-runs exactly the stale blobs. So it is bumped when the extractor gives other rows for the same file, and only
  then: a title, a display, a format, a reference or an identity is for the readers, and the new document replaces the stored one under
  the same version. The API must know a new element before a manifest has it, as it leaves out a manifest that it cannot read. An older
  extractor that runs afterwards puts its own document back.
- `PluginRun`, its one-property-per-plugin model and the neogit release per plugin go away.

The root `Tree` of a commit has the same property once an extractor has nothing left to extract from the files of the
commit:

```
(t:Tree).extracted_<extractor name> = <manifest version>      // every file below was looked at
```

- A commit without it shows only what its files share with other commits. **Nothing may be counted there**: 1,368
  binaries in one release and 38 in the next one can be the same system, half analyzed.
- The runner writes it last, when no file failed. An `Unavailable` file is not left to extract. For an extractor that
  selects by MIME type, every file needs a type first: otherwise nothing tells which files it wants.
- Only the current version counts: a version bump makes the commit incomplete until it is extracted again.
- What is attached to the root itself has the same record, so one rule tells whether a kind can be counted. For a
  `TreeExtractor` it is also the run record: the hash of the root covers every file, so the same system is never extracted
  twice, and one file that cannot be read leaves the whole of it to do again.

This replaces the "edge from the blob to the extraction root" considered earlier: symbols have
thousands of roots per blob and an empty extraction has none, so an edge cannot carry the record.

Limit: the record is keyed by blob hash, not by path. If the same bytes appear at a path where an
extractor would name its top-level items differently, they keep the first name. And what was extracted from a file is at every
path of its bytes, selected or not: a copy of a configuration file in `/usr/share` has the same resources, and counts in a
census. What is about the configuration that a system really uses is therefore the work of a `TreeExtractor`: sudoers was the
first case (Ubuntu 26.04 has a second copy, in `/usr/share/sudo-common`).

#### A file known by its hash only

The bytes of a file can be out of reach when its SHA-1 is known: an index lists it, and no server has it any more. The hash of a
`Blob` is the plain SHA-1 of its bytes, so the file can still be committed, and its `Tree` is the one that the real file would give.

```
(b:Blob).absent = 1      // committed by its hash (Neogit.commit(hashes=...)), its bytes are in no storage
```

- Every extractor that selects the file records it `Unavailable`. An extractor that selects by MIME type does not wait for its type: a
  commit with such a file can be fully analyzed.
- Only a missing object **with** this mark is unavailable. Without it, a missing object is a failure to try again: it can be the wrong
  storage.
- A commit that has the bytes removes the mark. What was recorded unavailable is then extracted with `--retry-unavailable`.
- Like a run record, it is bookkeeping: it is not in the `filesystem` manifest, and readers ignore it.

### Hashes

- **Existing kinds keep their hash function** (`Tree`, `WinRegKey`, `WinRegValue`, `Struct`,
  `StructField`, `Symbol`). The extractor passes it as `Manifest.hashers[kind]`. Stored hashes must
  not change: the port is checked against golden hashes taken from `master`.
- **New kinds use hash v1**, kind-tagged SHA-256:

```
sha256( "v1\0" kind "\0" canonical_json(props) "\0" content "\0"
        for each child sorted by (kind, name):  kind "\0" name "\0" child_hash "\n" )
canonical_json = json.dumps(props, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
```

  An empty file and an empty directory can no longer collide, and a kind can never be mistaken for
  another.

### fsck

`neogit fsck` recomputes container hashes from the graph (child names and hashes) and reports
mismatches, for hash v1 kinds and for the legacy container kinds whose rule is known (`Tree`,
`WinRegKey`, `Struct`). Leaves whose content is not in the graph (`Blob`, truncated values) are
skipped.

## Read side

Seven query shapes serve every display mode:

| Shape | Arguments | Serves |
|---|---|---|
| snapshot | one node | file tree, registry tree, symbol table, struct layout |
| diff | two nodes | every diff view |
| history | one selector, a commit range | timeline of a file, key, struct or field |
| matrix | selectors × commits | heatmap, N-way comparison, provenance |
| census | an entry point below a directory, a path of names and a property, commits | share of the files with a flag, by release |
| references | a node | since when something refers to it or to what is below it |
| lifespans | a kind | every node of the kind: its first and last commit in each branch, and its references |

A **selector** is a path of edge names from a commit: the filesystem path, then optionally an
entry-point relationship and names below it. Example:
`/Windows/System32/ntoskrnl.exe` + `HAS_STRUCT` + `_EPROCESS` + `Token`.

A **census** is about every item that one entry point attaches to the files below a directory, written as a
selector: `/usr/bin::HAS_ELF`. The value of an item is a property of its node, or of the node that a path
of edge names leads to below it (`Service/ProtectSystem`, then `value`), or whether that node is there.
An item counts once per path of its file. Three queries:

- `census`: per commit, the number of items with each value, without a value, and in total, and whether the commit was
  fully analyzed ([run record](#run-record)). Readers show no number for a commit that was not. `lifespans` tells how
  many such commits a branch has.
- `censusItems`: the items behind one number (a commit and a value).
- `censusChanges`: the items that are in two commits at the same path with another value in each, and how
  many went from each value to each other one. A directory that is a symlink in the other commit is the
  same path as its target: `/bin/su` and, since the merge of `/usr`, `/usr/bin/su`. The hash of a symlink is
  the SHA-1 of its target, which tells where it leads. "Which binaries lost the flag" is one of these transitions.

The base of a share is part of the question: one directory or several (`also`), with what is further down or not
(`direct`: the libraries of `/usr/lib64`, without the plugins), and only the items whose own properties have some values
(`where`: `machine` is `x86_64`, `state` is `loadable`).

An entry point can be an attribute (no `display`). The API refuses more than 100 commits, 20,000 counts
(commits × values) or 1,000,000 rows of directories × values, and a query stops after 60 s.

### Entry points on the root directory

A resource about a whole system, such as the setuid files (`Tree -[HAS_PRIVILEGED_FILE]-> PrivilegedFile`),
is attached to the root `Tree` of the commit:

- The writer attaches it to that directory only: the capture (`Neogit.attach`), or a `TreeExtractor`. The name of an item
  about a file is the absolute path of the file (`/usr/bin/sudo`). Any other name must stay the same from one release to
  the next: `net-pf rxrpc`, without the version of the kernel.
- In a diff of such a table, a name that is a path follows a directory that is a symlink in the other commit, as in
  `censusChanges`: the merge of `/usr/sbin` in `/usr/bin` changes no row.
- **A node that has children of its own is compared by them alone.** What is attached to it is another
  diff, asked for by the name of the relationship (`/::HAS_PRIVILEGED_FILE`, the `entry_point` argument of
  the procedure). So a filesystem diff is the same with and without such a resource. A node whose kind has
  no children (a `Blob`) is compared by what is attached to it.
- Every other reader follows the edge where it is. Only a root has it, so the table is offered once, on
  `/`. A selector goes through it like through any other: `/::HAS_PRIVILEGED_FILE/%2Fusr%2Fbin%2Fsudo`.
- A census below a directory keeps the items whose name is a path in this directory.

Limit: the hash of a `Tree` covers names and contents only. Two commits with the same files share one
root, so they share what is attached to it, even if the modes differ; and a directory with exactly the
files of another captured system has what is attached to that system.

### Rules of the API and the frontend

API rules:

- No resource label or relationship type appears in API or frontend source. They come from the
  manifests, and anything interpolated into Cypher is checked against them.
- The diff procedure recurses on any node that has named children; it has no label list. It reads
  the manifests to know the entry points, which it follows only when the diff starts on the node
  they attach to, by name when that node has children of its own. **A graph without manifests is therefore unsafe**: a filesystem diff would enter
  every changed binary. Manifests must be installed before the new JAR or API is deployed.
- The frontend picks a renderer from the entry point's `display`. A custom renderer is registered
  under a display name; nothing else is per kind.
- The URL is the only source of view state.

## Sources (capture)

A capture source is anything that yields a read-only directory: a Packer VM disk, a disk or cloud
image, a root filesystem tarball, a container image, a binary package (a `.deb`, with its control
files under `/DEBIAN/`). OS families differ in the source and in the catalogue, not in code.
Extractors select by path pattern or MIME type.

- The history of a cloud image (`capture_series [<image>]`) is a branch `cloud-builds/<image>` with the first build of each
  quarter, dated by the build. The branch of the distribution keeps one commit per release.
- A package history (`capture_history <package>`) is a branch with one commit per version, taken from
  snapshot.debian.org or Launchpad.
- An installation medium (`capture_media`) is a commit with its EFI directory only, read from an installation tree or,
  with range requests, from its ISO.
- A list that changes (`capture_revocations`) is a branch with the whole list in each commit, dated by its publication.
- The updates of Windows (`capture_updates [<line>]`) are branches `windows-updates/<build>` with one commit per cumulative update, named
  after it (`KB5082123`) and dated by its release: the first one of each quarter, and each one that brings a new driver blocklist. The tree
  has 41 files, not a system. Each commit has all of them: one that the update does not have is there in its last version, otherwise the
  timeline would show that it was removed. A file without bytes and without a known SHA-1 is left out, and the description of the commit
  names it with its SHA-256: the timeline shows a gap there. **A share must never be counted on these branches**: the description of each commit says so.
  Which file each update has comes from Winbindex, read at run time; the bytes come from the symbol server of Microsoft, then from the
  packages of the Update Catalog (`--source=packages`: from the packages only). Each one is checked with its SHA-256.
- A source also yields what the directory cannot keep: the files with a setuid or setgid bit or with
  file capabilities, read from the mount or from the tar headers. The builder stores them at capture
  time on the root `Tree` (manifest `privileged`, see "Entry points on the root directory").
- An extractor whose output is too large to run on every commit (`strings`) is on demand:
  `runner extract` runs it only when it is named.

## Terms of use

`capture_updates` downloads files of Microsoft. They stay on the server that runs it: nothing is redistributed, nothing is decompiled, and
what is read is headers, signatures and resources. This is not legal advice. These are the sentences that matter, read on 2026-12-28.

**Symbol server** ([license terms](https://learn.microsoft.com/en-us/legal/windows-sdk/microsoft-symbol-server-license-terms), June 2022):

- "BY USING THE SYMBOL SERVER, including without limitation as it may be accessed by any Microsoft or third-party tools or services, YOU
  ACCEPT THESE TERMS."
- "You may use the Microsoft Symbol Server to download and make any number of copies of the symbols, binary code, and other executables
  [...] solely for purposes of performance, security or functional debugging and testing of your software as used with Microsoft software, or
  as otherwise authorized by Microsoft."
- "You may not [...] reverse engineer or decompile the binary code or executables, or otherwise attempt to derive the source code for the
  binary code or executables, except as necessary to carry out performance, security or functional debugging of your software [...]"
- "You may not [...] share, publish, rent, or lease the Symbol Items, or provide the Symbol Items as stand-alone offerings for others to
  use."

**Update Catalog** ([FAQ](https://www.catalog.update.microsoft.com/faq.aspx), "What are the legal terms"):

- "Your use of the Microsoft Update Catalog is subject to the Terms of Use. Software updates you receive through the Microsoft Update Catalog
  are governed by any license terms that come with them. If no license terms come with them, they may be governed by the original license
  agreement for the software to which they apply."

Its link leads to a general page about copyright. The [Terms of Use](https://www.microsoft.com/en-us/legal/terms-of-use) of Microsoft
(7 February 2022) say:

- "Unless otherwise specified, the Services are for your personal and non-commercial use. You may not modify, copy, distribute, transmit,
  display, perform, reproduce, publish, license, create derivative works from, transfer, or sell any information, software, products or
  services obtained from the Services."
- "Without limiting the foregoing, copying or reproduction of the software to any other server or location for further reproduction or
  redistribution is expressly prohibited, unless such reproduction or redistribution is expressly permitted by the license agreement
  accompanying such software."

Neither names research on the files. The project already read files and PDBs from the symbol server (extractor `symbols`, download links of
the API). A refusal of the symbol server costs an option, `--source=packages`, not a rewrite.

## What the stored facts do not say

- **Module autoload** (`autoload`): a distribution can keep a module from being loaded by removing its alias from the kernel, as
  Debian does for `rds` or `ax25`. Nothing in the image tells it from a module that never had one, so there is no row, and
  no `blocked`. Comparing with another distribution or an older release shows it.
- **Traffic control modules** have a row in every version of the kernel: before Linux 6.9 it asked for them by name
  (`act_pedit`), and since then by alias (`net-act-pedit`). Their `aliases` property tells which. The other modules that are
  asked for by name are not listed, except those of `AF_ALG`.
- **Sockets** (`services`): `any_user` is about the mode of the socket file only. A directory above it or the service can
  refuse, and an abstract name or a port has no such property. A unit has one row per address: count the units by `socket`.
- **Canary** (`elf`): without the symbol `__stack_chk_fail`, it is only looked for in the code of x86-64 files.
- **PE files**: flags such as `guard_cf` or `cet_compat` mean little for a .NET assembly: leave out the ones that are `managed`.
- **Code integrity policies** (`cipolicy`): a policy does not say if the hash of a rule is the Authenticode hash of a file or the
  one of its first page. Only the first is in `pe` and `bootimage`, so a rule that leads to no file proves nothing. A rule
  without `scenarios` is written in the policy, but nothing applies it.
  A reference from the certificate of a file (`PeSigner`) is not a denial either: the rule can also want a publisher, an OEM or a
  file with a version. A file that is only signed by a catalog has no `PeSigner`.
- **The name of a commit is what the capture was told.** `win11-25h2-26100.265` has a kernel 10.0.26100.6584 (`file_version` of
  `ntoskrnl.exe`): its files are of another build than its name.

## Repository wiring on `next`

The three Python packages are in one repository, `osw-builder`, in the directories `neogit/`,
`oswatcher-plugins/` and `osw-builder/`. They depend on each other by path (`../neogit`,
`../oswatcher-plugins`), so one change needs no release. neogit is still released on PyPI,
oswatcher-plugins no longer is.

## Outcome on `next`

| Hand-written lines, tests and generated files excluded | `master` | `next` |
|---|---|---|
| neogit | 5,488 | 6,966 |
| oswatcher-plugins | 5,649 | 1,864 |
| osw-builder | 4,770 | 5,126 |
| oswatcher-procedures | 284 | 340 |
| graphql-api | 4,083 | 3,992 |
| frontend | 10,721 | 6,422 |
| Total | 30,995 | 24,710 |

- A new resource kind is one extractor file plus one line in `EXTRACTORS`
  (`oswatcher-plugins/plugins/plugins/__init__.py` in `osw-builder`). The toy `ini` kind of the fixture corpus is
  extracted, stored, diffed, browsed, searched and shown in the heatmap, timeline and provenance
  views with no code naming it.
- No file of the diff procedure, the API or the frontend names a registry or struct label any more.
- Added on the way: `neogit fsck`, stored syscalls, MIME types as a resource, capture without a VM,
  the `matrix` query, and the heatmap, N-way comparison, timeline and provenance views.

Deploying it on an existing graph: run `runner migrate` (24 s on the published corpus) before the
new JAR and API start, and the JAR before the API, which passes it `entry_point`.

## Findings

- `neogit fsck --kind Tree` on the published corpus: 821 of 718,902 trees (0.11%, in 73 commits) do
  not match their own hash rule. 815 are a symlink to a directory sorted as a directory but stored
  as a blob; 5 are a directory sorted as a file; 1 is unexplained. One directory content exists
  under two hashes, which yields a false diff.
- `fsck` on `WinRegKey`: 2,389 of 824,794 keys do not match. They were written before a fix
  (`b427e11`) and lost a subkey that had the same name as a value.
- `Struct`: all 38,710 match. But the corpus predates the renaming of anonymous types: a fresh
  extraction of a Windows kernel gives different hashes for the types that contain one (290 of
  1,368 in `ntoskrnl.exe` 10.0.10240).
- A Debian cloud image is captured in 21 s without a VM (Debian 11 and 12 share 6,055 blob hashes).

## Open before `next` can become `master`

- The repositories `neogit` and `oswatcher-plugins` are replaced by directories of `osw-builder`: the PyPI
  token of neogit must be added there, and the two repositories archived.
- The published corpus dump must be migrated and republished before the new images are, since they
  refuse to work safely without manifests.
- The tree sort rule, the damaged registry keys and the old anonymous-type hashes each need a
  decision: repair in place, re-extract, or leave.

## Consequences

- The typed GraphQL schema (`winRegKeys`, `structs`, ...) is replaced by generic queries. External
  consumers of the typed schema break.
- Generic Cypher cannot use per-label hand tuning. Every generic query is measured against the query
  it replaces on the full corpus before the old one is deleted.
