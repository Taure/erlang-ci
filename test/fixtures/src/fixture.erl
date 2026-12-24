-module(fixture).
-moduledoc "Fixture for the integration tests.".

-export([hello/0]).

-doc """
Says hello.

```erlang
1> fixture:hello().
world
```
""".
hello() -> world.
