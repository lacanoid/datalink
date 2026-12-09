Sources of the diagrams
=======================

- `*.gv` in `docs/` are Graphviz: `dot -Tsvg modlco.gv -o modlco.svg`
- the sequence diagrams are made with `seq.py` by `make.py`: `cd docs/src && python3 make.py && mv *.svg ..`
- the other SVG files in `docs/` are drawn by hand, and are edited directly
