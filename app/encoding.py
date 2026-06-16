ALPHABET = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"

def encode_base62(num: int) -> str:
    if num == 0:
        return ALPHABET[0]
    chars = []
    while num:
        chars.append(ALPHABET[num % 62])
        num //= 62
    return "".join(reversed(chars))

def decode_base62(s: str) -> int:
    num = 0
    for ch in s:
        num = num * 62 + ALPHABET.index(ch)
    return num
