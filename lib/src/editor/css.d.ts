// The editor's stylesheet, taken in as text and put inside the element
declare module '*.css' {
	const text: string;
	export default text;
}
