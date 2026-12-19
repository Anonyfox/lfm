# Public Suffix List

`public_suffix_list.dat` is the Public Suffix List as published by the Public Suffix List project
(https://publicsuffix.org), unmodified, taken from https://github.com/publicsuffix/list at commit
12c041cdee5e0c1f58bbb79e9b5bb8866d556023. It is licensed under the Mozilla Public License, v. 2.0
(https://mozilla.org/MPL/2.0/).

lfm embeds its rules (comments and blank lines left out) to decide which hosts are one site, as
browsers decide which cookies and requests are third-party. To update it, replace the file with a
newer copy from publicsuffix.org and change the commit above.
