# tiny-corpus.cypher

A tiny corpus for the tests of everything that reads the graph: 106 nodes and 150 relationships, written by the real
`neogit commit` and the real extraction runner, then exported. It has the constraints, the nodes, the
relationships, the manifests (`filesystem` and `ini`) and the run records (`extracted_ini`, on the files and on the root
directories).

`ini` is a toy resource kind (`Blob -HAS_INI-> IniFile -HAS_SECTION-> IniSection -HAS_KEY-> IniKey {value}`). No code
that reads the graph may name it: it proves that the read side only depends on the manifests.

There is no object storage: the bytes of the files are not available. There are no `MimeType` nodes.

## Load

The script is idempotent. A statement ends with `;` at the end of a line, and nothing else does, so a client that
runs one statement at a time can split the file on `";\n"`.

```bash
cypher-shell < tiny-corpus.cypher
```

## Commits

```
tiny                                     tiny-1.0
54cb4f7  tiny-2.0                        1252472  KB-0003
   |                                     f172f75  KB-0002
   |                                     6a13983  KB-0001
   +---------> 3977b43  tiny-1.0 <----------+
```

| Commit | Branch | Date | Hash |
|---|---|---|---|
| `tiny-1.0` | `tiny`, `tiny-1.0` | 2024-01-01 | `3977b43c49945b480631e67b1bc060e50c7a3497` |
| `KB-0001` | `tiny-1.0` | 2024-02-01 | `6a1398396024408d266461e22ef39676bf693d89` |
| `KB-0002` | `tiny-1.0` | 2024-03-01 | `f172f75247b08f614ccf9772962ec8d180cfe3a2` |
| `KB-0003` | `tiny-1.0` | 2024-04-01 | `125247257cb55ab3fa761964dba1c5dd5775a8d7` |
| `tiny-2.0` | `tiny` | 2025-01-01 | `54cb4f7715cce14dcb131f273c92d181bc42a5e0` |

## Paths worth testing

| Path | What happens |
|---|---|
| `/etc/app.ini` | Changes in every commit except `KB-0003`, see below |
| `/etc/shared.ini` | Never changes. Same blob as `/usr/share/defaults/shared.ini`. Its `[empty section]` has no keys, and `greeting` is `Voilà, "ça" marche` |
| `/etc/plugins` | A file, then a directory with `a.ini` and `b.ini` from `KB-0002` |
| `/etc/plugins/b.ini` | `[plugin] enabled` goes from `no` to `yes` in `KB-0003` |
| `/etc/old-name.conf` | Renamed to `/etc/new-name.conf` by `KB-0003`, same content |
| `/usr/lib/patch.ini` | Added by `KB-0001`, renamed to `/usr/lib/patch-renamed.ini` by `KB-0003` |
| `/usr/share/doc/Résumé 日本語.txt` | Deleted by `KB-0002`, which leaves `/usr/share/doc` empty |
| `/usr/share/réglages/été.ini` | Section `Paramètres`, keys `Température` and `emoji` (🌞). The directory is deleted by `tiny-2.0` |
| `/opt/new-app/config.ini` | Added by `tiny-2.0`, with its directories |
| `/etc/hostname` | Not an INI file. Changes in `KB-0001` and `tiny-2.0` |
| `/etc/empty.conf` | Empty file (`da39a3ee…` as a `Blob`) |
| `/var/spool` | Empty directory (`da39a3ee…` as a `Tree`) |
| `/usr/bin/tiny-link` | Symlink to `tiny`: a blob whose content is the target |

`/etc/app.ini`, from its entry point `HAS_INI` named `ini`:

| Section / key | `tiny-1.0` | `KB-0001` | `KB-0002`, `KB-0003` | `tiny-2.0` |
|---|---|---|---|---|
| `server/host` | `localhost` | `localhost` | `0.0.0.0` | `localhost` |
| `server/port` | `80` | `8080` | `8080` | `443` |
| `server/tls` | | `on` | `on` | `on` |
| `log/level` | `info` | `info` | | `warning` |
| `log/path` | `/var/log/app` | `/var/log/app` | | `/var/log/app` |
| `cache/size` | | | `64` | |

## Regenerate

The corpus is described in `neogit/neogit/testing/corpus.py` (repo `OSWatcher/osw-builder`). It is deterministic: the
same description gives the same file. From the `neogit/` directory of that repository, with an **empty** Neo4j database (`NEOGIT_NEO4J__*`
says which one):

```bash
python -m neogit.testing.corpus ../../oswatcher/fixtures/tiny-corpus.cypher
```

The command prints the commit hashes. Update this page if they change.
