// One exclusive GPU lane for frame, resize, PMREM, or other maintenance.
// A promise may outlive its epoch; cancellation is NOT a GPU completion.
export class LifecycleGPUQueue {
  constructor(scope) {
    this.scope=Object.freeze({...scope});this.active=true;this.retired=false;
    this.current=null;this.sequence=0;
  }
  begin(kind) {
    if(!['frame','resize','maintenance'].includes(kind))throw Error('unknown GPU work');
    if(!this.active||this.retired||this.current)return null;
    const controller=new AbortController();
    const ticket=Object.freeze({scope:this.scope,id:++this.sequence,kind,signal:controller.signal});
    this.current={ticket,controller,started:false};
    return ticket;
  }
  valid(ticket) {
    return this.active&&!this.retired&&this.current?.ticket===ticket&&!ticket.signal.aborted;
  }
  checkpoint(ticket) {
    if(!this.valid(ticket))throw Error('stale GPU work');
  }
  // Work must check at each await boundary and before mutations. Completion
  // callbacks only commit through this gate; no inference from abort.
  async execute(ticket,work,commit) {
    this.checkpoint(ticket);
    if(this.current.started)throw Error('GPU ticket already executing');
    this.current.started=true;
    try {
      const value=await work(ticket.signal,()=>this.checkpoint(ticket));
      if(!this.valid(ticket))return {status:'discarded'};
      commit(value);
      return {status:'completed'};
    } catch(error) {
      if(!this.valid(ticket))return {status:'discarded'};
      this.retired=true;this.active=false;this.current.controller.abort();
      throw error;
    } finally {
      if(this.current?.ticket===ticket)this.current=null;
    }
  }
  suspend() {
    if(!this.active)return {rebuild:this.retired};
    this.active=false;
    // Do not reuse the context when a frame/fence/resize/PMREM is outstanding.
    // Underlying GPU work may remain in flight even if JS cooperates.
    if(this.current){this.retired=true;this.current.controller.abort();}
    return {rebuild:this.retired};
  }
  resume(scope) {
    if(this.active||this.retired||this.current)return false;
    if(scope.sessionID!==this.scope.sessionID||scope.generation!==this.scope.generation||
       !Number.isSafeInteger(scope.epoch)||scope.epoch<=this.scope.epoch)return false;
    this.scope=Object.freeze({...scope});this.active=true;return true;
  }
  retire() {this.active=false;this.retired=true;this.current?.controller.abort();}
}
