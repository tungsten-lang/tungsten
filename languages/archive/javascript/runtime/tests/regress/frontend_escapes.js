// expect: 4 0 128512 true
const text = "A\0\u{1F600}";
console.log(text.length, text.charCodeAt(1), text.codePointAt(2),
            text === String.fromCharCode(65, 0, 0xD83D, 0xDE00));
