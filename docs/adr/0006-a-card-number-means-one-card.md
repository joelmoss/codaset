# 6. A card number means one card for good

Accepted. People say, search for and quote a card's number, such as CODA-12, in commits and pull
requests that are never edited. So a number must never come to mean a different card.

A code belongs to its project within an organisation for good. It is not free again when the
project changes its code or is deleted, so another project that wants it is refused and picks
another. Letting the newest project have it would have made CODA-12 in an old commit find the
wrong card, and keeping both would have made people choose between two.

A number is one more than the highest the project has given, counting cards since deleted or moved
away. A card that changes project gets a number there and keeps its old one as another way to find
it. If it goes back, or the move is undone, it has its old number again. A card in no project has no
number to show, but its old ones still find it.

Codes and numbers therefore have no foreign key to the project, and a number keeps its row when its
card is deleted. A number is given under the project's lock (ADR 0005), which creating a card and
relocating one already take. Codes are unique in an organisation, not everywhere, so a search looks
only among the cards the person can see.
