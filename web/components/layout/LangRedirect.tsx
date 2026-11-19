// "/" is in Czech. A visitor whose browser prefers Slovak or Polish and who comes from outside the site
// (typed address, search, link) goes to /sk/ or /pl/; someone who clicked through the site stays.
const script = `try{var r=document.referrer;if(!r||r.indexOf(location.origin)!==0){var l=((navigator.languages&&navigator.languages[0])||navigator.language||"").slice(0,2).toLowerCase();if(l==="sk"||l==="pl")location.replace("/"+l+"/")}}catch(e){}`;

export function LangRedirect() {
  return <script dangerouslySetInnerHTML={{ __html: script }} />;
}
