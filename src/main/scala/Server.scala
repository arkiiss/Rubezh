package rubezh

import akka.NotUsed
import akka.actor.{Actor, ActorLogging, ActorRef, ActorSystem, Props, Terminated}
import akka.http.scaladsl.Http
import akka.http.scaladsl.model.ws.{BinaryMessage, Message, TextMessage}
import akka.pattern.pipe
import akka.stream.{BoundedSourceQueue, QueueOfferResult, SystemMaterializer}
import akka.stream.scaladsl.{Flow, Framing, Keep, Sink, Source, Tcp}
import akka.util.ByteString
import spray.json._

import java.io.File
import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.Paths
import java.security.SecureRandom
import java.util.UUID
import java.util.concurrent.TimeUnit
import scala.concurrent.{Await, ExecutionContext, Future, Promise}
import scala.concurrent.duration._
import scala.util.{Failure, Success, Try}

object Wire {
  def obj(entries: (String, JsValue)*): JsObject = JsObject(entries.toMap)
  def string(d: JsObject, key: String): String =
    d.fields.get(key).collect { case JsString(value) => value }.getOrElse("")
  def number(d: JsObject, key: String): Int =
    d.fields.get(key).collect { case JsNumber(value) if value.isValidInt => value.toInt }.getOrElse(-1)
  def error(code: String): JsObject = obj("type" -> JsString("error"), "code" -> JsString(code))

  private val random = new SecureRandom
  def roomCode(): String = {
    val alphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"
    (1 to 6).map(_ => alphabet(random.nextInt(alphabet.length))).mkString
  }
  def token(): String = UUID.randomUUID().toString
}

final class Engine(executable: String, directory: File)(implicit val workers: ExecutionContext) {
  import Wire._

  def command(script: String, args: String*): ProcessBuilder =
    new ProcessBuilder((Seq(executable, "-q", "-s", new File(directory, script).getAbsolutePath, "--") ++ args): _*)
      .redirectError(ProcessBuilder.Redirect.INHERIT)

  def run(request: JsObject): JsObject = {
    val process = command("engine.pl").start()
    try {
      val input = process.getOutputStream
      try input.write((request.compactPrint + "\n").getBytes(UTF_8))
      finally input.close()
      if (!process.waitFor(5, TimeUnit.SECONDS)) throw new IllegalStateException("Prolog engine timeout")
      if (process.exitValue() != 0) throw new IllegalStateException("Prolog engine exited with an error")
      new String(process.getInputStream.readAllBytes(), UTF_8).parseJson.asJsObject
    } finally {
      if (process.isAlive) process.destroyForcibly()
      process.getInputStream.close()
    }
  }

  def initial(): JsObject = run(obj("op" -> JsString("init"))).fields("state").asJsObject

  def applyAction(state: JsObject, action: JsObject, solo: Boolean): Future[JsObject] = Future {
    run(obj("op" -> JsString("apply"), "state" -> state, "action" -> action, "solo" -> JsBoolean(solo)))
  }
}

final case class Peer(id: String, out: BoundedSourceQueue[String], botAllowed: Boolean) {
  def send(message: JsObject): Unit =
    if (out.offer(message.compactPrint) == QueueOfferResult.Dropped) out.complete()
}

object Lobby {
  final case class Connected(peer: Peer)
  final case class Received(id: String, line: String)
  final case class Disconnected(id: String)
  final case class Think(job: String, state: JsObject, history: Vector[JsObject], room: ActorRef)
  final case class BotAnswer(job: String, action: Option[JsObject])
  private case object PruneJobs
}

final class Lobby(engine: Engine, initial: JsObject, botSecret: String, botReady: Promise[Unit]) extends Actor with ActorLogging {
  import Lobby._
  import Room._
  import Wire._
  import context.dispatcher

  private var clients = Map.empty[String, Peer]
  private var rooms = Map.empty[String, ActorRef]
  private var currentRoom = Map.empty[String, ActorRef]
  private var bot = Option.empty[Peer]
  private var jobs = Map.empty[String, (ActorRef, Long)]
  private val cleanup = context.system.scheduler.scheduleWithFixedDelay(10.seconds, 10.seconds, self, PruneJobs)
  override def postStop(): Unit = cleanup.cancel()

  private def leave(id: String): Unit = {
    currentRoom.get(id).foreach(_ ! Leave(id))
    currentRoom -= id
  }

  private def enter(peer: Peer, room: ActorRef, resume: String): Unit = {
    leave(peer.id)
    currentRoom += peer.id -> room
    room ! Enter(peer, resume)
  }

  private def enterNew(peer: Peer, mode: String): Unit = {
    if (rooms.size >= 128) peer.send(error("room_limit"))
    else {
      val code = Iterator.continually(roomCode()).find(c => !rooms.contains(c)).get
      val room = context.actorOf(Props(new Room(code, mode, initial, engine, self)), code)
      context.watch(room)
      rooms += code -> room
      enter(peer, room, "")
    }
  }

  private def handle(peer: Peer, request: JsObject): Unit = string(request,"type") match {
    case "botHello" if peer.botAllowed && string(request,"secret") == botSecret =>
      bot.foreach(_.out.complete())
      bot = Some(peer)
      botReady.trySuccess(())
    case "botResult" if bot.exists(_.id == peer.id) =>
      val id = string(request, "job")
      jobs.get(id).foreach { case (room, _) =>
        room ! BotAnswer(id, request.fields.get("action").collect { case action: JsObject => action })
      }
      jobs -= id
    case "create" =>
      string(request,"mode") match {
        case "online" => enterNew(peer, "online")
        case "solo"   => enterNew(peer, "solo")
        case _        => peer.send(error("invalid_command"))
      }
    case "join" =>
      val code = string(request,"room").trim.toUpperCase(java.util.Locale.ROOT)
      val resume = string(request,"token")
      rooms.get(code) match {
        case Some(room) if currentRoom.get(peer.id).contains(room) && resume.isEmpty =>
          peer.send(error("already_joined"))
        case Some(room) => enter(peer, room, resume)
        case None       => peer.send(error("room_missing"))
      }
    case "leave" => leave(peer.id)
    case "act" =>
      currentRoom.get(peer.id) match {
        case Some(room) => room ! Act(peer, request)
        case None       => peer.send(error("room_missing"))
      }
    case "ping" => peer.send(obj("type" -> JsString("pong")))
    case _ => peer.send(error("invalid_command"))
  }

  def receive: Receive = {
    case Connected(peer) if clients.size >= 512 => peer.out.complete()
    case Connected(peer) => clients += peer.id -> peer
    case Received(id, line) => clients.get(id).foreach { peer =>
      Try(line.parseJson.asJsObject) match {
        case Success(request) => handle(peer, request)
        case Failure(_)       => peer.send(error("invalid_json"))
      }
    }
    case Disconnected(id) =>
      if (bot.exists(_.id == id)) {
        bot = None
        jobs.foreach { case (job, (room, _)) => room ! BotAnswer(job,None) }
        jobs = Map.empty
      }
      leave(id)
      clients -= id
    case Think(job, state, history, room) =>
      bot match {
        case Some(peer) if jobs.size < 8 =>
          jobs += job -> (room -> System.nanoTime())
          peer.send(obj("type" -> JsString("think"), "job" -> JsString(job),
            "state" -> state, "history" -> JsArray(history)))
        case _ => room ! BotAnswer(job,None)
      }
    case PruneJobs =>
      val cutoff = System.nanoTime() - 28.seconds.toNanos
      val (expired, live) = jobs.partition { case (_, (_, start)) => start < cutoff }
      expired.foreach { case (job, (room, _)) => room ! BotAnswer(job,None) }
      jobs = live
    case Terminated(room) =>
      rooms = rooms.filterNot(_._2 == room)
      currentRoom = currentRoom.filterNot(_._2 == room)
      jobs = jobs.filterNot(_._2._1 == room)
  }
}

object Room {
  final case class Enter(peer: Peer, token: String)
  final case class Leave(id: String)
  final case class Act(peer: Peer, request: JsObject)
  private final case class Checked(result: Try[JsObject], peer: Option[Peer], action: JsObject)
  private final case class Seat(token: String, peer: Option[Peer])
  private case object Expire
}

final class Room(code: String, mode: String, initial: JsObject, engine: Engine, lobby: ActorRef)
    extends Actor with ActorLogging {
  import Room._
  import Lobby._
  import Wire._
  import context.dispatcher

  private var seats = Map.empty[Int, Seat]
  private var board = initial
  private var recentBoards = Vector.empty[JsObject]
  private var botFallback = Option.empty[JsObject]
  private var revision = 0
  private var checking = false
  private var botJob = Option.empty[String]
  private var last = Option.empty[JsObject]
  private var started = false
  private var activity = System.nanoTime()
  private val expires = context.system.scheduler.scheduleWithFixedDelay(1.minute, 1.minute, self, Expire)
  override def postStop(): Unit = expires.cancel()

  private def online(seat: Int): Boolean = seats.get(seat).exists(_.peer.nonEmpty)
  private def active: Boolean = online(1) && (mode == "solo" || online(2))
  private def activePeers: Iterable[Peer] = seats.values.flatMap(_.peer)
  private def movePending: Boolean = checking || botJob.nonEmpty

  private def publish(): Unit = {
    val message = obj(
      "type" -> JsString("state"), "room" -> JsString(code), "mode" -> JsString(mode),
      "revision" -> JsNumber(revision), "board" -> board,
      "northOnline" -> JsBoolean(online(1)), "southOnline" -> JsBoolean(mode == "solo" || online(2)),
      "started" -> JsBoolean(started), "active" -> JsBoolean(active),
      "busy" -> JsBoolean(movePending), "last" -> last.getOrElse(JsNull)
    )
    activePeers.foreach(_.send(message))
  }

  private def maybeBot(): Unit = {
    if (mode == "solo" && active && number(board,"turn") == 2 && number(board,"winner") == 0 && !movePending) {
      val job = token()
      botJob = Some(job)
      lobby ! Think(job,board,recentBoards,self)
    }
  }

  private def join(peer: Peer, resume: String): Unit = {
    val existing = seats.collectFirst { case (i, seat) if resume.nonEmpty && resume == seat.token => i }
    val free =
      if (resume.nonEmpty) None
      else (1 to (if (mode == "solo") 1 else 2)).find(i => !seats.contains(i))
    existing.orElse(free) match {
      case Some(i) =>
        val ticket = seats.get(i).fold(token())(_.token)
        seats.get(i).flatMap(_.peer).filterNot(_.id == peer.id).foreach(_.send(error("seat_moved")))
        seats += i -> Seat(ticket,Some(peer))
        activity = System.nanoTime()
        started = started || active
        peer.send(obj("type" -> JsString("joined"), "room" -> JsString(code), "mode" -> JsString(mode),
          "seat" -> JsNumber(i), "token" -> JsString(ticket)))
        maybeBot()
        publish()
      case None => peer.send(error(if (resume.nonEmpty) "invalid_ticket" else "room_full"))
    }
  }

  private def check(action: JsObject, peer: Option[Peer]): Unit = {
    checking = true
    publish()
    val destination = self
    engine.applyAction(board, action, mode == "solo")
      .map(value => Checked(Success(value),peer,action))
      .recover { case cause => Checked(Failure(cause),peer,action) }
      .pipeTo(destination)
  }

  private def accept(peer: Peer, request: JsObject): Unit = {
    val seat = seats.collectFirst { case (i, slot) if slot.peer.exists(_.id == peer.id) => i }
    val problem =
      if (seat.isEmpty) Some("not_joined")
      else if (number(board,"winner") != 0) Some("finished")
      else if (!active) Some("waiting")
      else if (movePending) Some("busy")
      else if (!seat.contains(number(board,"turn"))) Some("not_your_turn")
      else if (number(request,"revision") != revision) Some("old_revision")
      else None
    problem match {
      case Some(code) => peer.send(error(code))
      case None => request.fields.get("action") match {
        case Some(action: JsObject) => check(action, Some(peer))
        case _ => peer.send(error("invalid_action"))
      }
    }
  }

  def receive: Receive = {
    case Enter(peer, ticket) => join(peer,ticket)
    case Leave(id) =>
      seats.collectFirst { case (i, seat) if seat.peer.exists(_.id == id) => i }.foreach { i =>
        activity = System.nanoTime()
        seats += i -> seats(i).copy(peer=None)
        publish()
      }
    case Act(peer, request) => accept(peer,request)
    case Checked(outcome, peer, action) =>
      checking = false
      outcome match {
        case Success(response) if response.fields.get("ok").contains(JsBoolean(true)) =>
          val actor = number(board,"turn")
          if (mode == "solo") recentBoards = (recentBoards :+ board).takeRight(24)
          board = response.fields("state").asJsObject
          botFallback = response.fields.get("fallback").collect { case move: JsObject => move }
          revision += 1
          last = Some(obj("seat" -> JsNumber(actor), "action" -> action))
          activity = System.nanoTime()
          maybeBot()
        case Success(response) =>
          val message = error(string(response,"code"))
          peer.fold(activePeers.foreach(_.send(message)))(_.send(message))
        case Failure(cause) =>
          log.error(cause,"Prolog engine request failed")
          val message = error("engine_error")
          peer.fold(activePeers.foreach(_.send(message)))(_.send(message))
      }
      publish()
    case BotAnswer(job, choice) if botJob.contains(job) =>
      botJob = None
      if (active) choice.orElse(botFallback).foreach(check(_, None))
      publish()
    case BotAnswer(_, _) => ()
    case Expire =>
      val idle = (System.nanoTime() - activity).nanos
      if (!movePending && (idle > 2.hours || (idle > 20.minutes && activePeers.isEmpty))) {
        activePeers.foreach(_.send(error("room_expired")))
        context.stop(self)
      }
  }
}

object Server {
  import akka.http.scaladsl.server.Directives._
  import Lobby._
  import Wire._

  private val MaxMessage = 8192
  private def env(name: String, default: String): String = sys.env.getOrElse(name, default)

  private def channel(lobby: ActorRef, botAllowed: Boolean): Flow[String, String, NotUsed] =
    Flow.fromMaterializer[String, String, NotUsed] { (mat, _) =>
      val (queue, outgoing) = Source.queue[String](64).preMaterialize()(mat)
      val peer = Peer(token(),queue,botAllowed)
      lobby ! Connected(peer)
      val incoming = Sink.foreach[String](line => lobby ! Received(peer.id,line))
      Flow.fromSinkAndSourceCoupled(incoming,outgoing).watchTermination() { (_, complete) =>
        complete.onComplete { _ =>
          queue.complete()
          lobby ! Disconnected(peer.id)
        }(ExecutionContext.parasitic)
        NotUsed
      }
    }.mapMaterializedValue(_ => NotUsed)

  def main(args: Array[String]): Unit = {
    implicit val system: ActorSystem = ActorSystem("Rubezh")
    implicit val materializer: akka.stream.Materializer = SystemMaterializer(system).materializer
    implicit val ec: ExecutionContext = system.dispatcher
    val blocking = system.dispatchers.lookup("prolog-dispatcher")
    val engine = new Engine(env("SWIPL","swipl"), Paths.get(env("PROLOG_DIR","prolog")).toFile)(blocking)
    val bindHost = env("BIND_HOST","0.0.0.0")
    val httpPort = env("HTTP_PORT","8080").toInt
    val tcpPort = env("TCP_PORT","5000").toInt

    try {
      val initial = engine.initial()
      val secret = token()
      val botReady = Promise[Unit]()
      val lobby = system.actorOf(Props(new Lobby(engine,initial,secret,botReady)), "lobby")
      def bindTcp(host: String, port: Int, forBot: Boolean) = Tcp().bind(host,port)
        .toMat(Sink.foreach { connection =>
          val frames = Framing.delimiter(ByteString("\n"),MaxMessage,allowTruncation=false)
          connection.handleWith(frames.map(_.utf8String).via(channel(lobby,forBot))
            .map(line => ByteString(line + "\n")))
        })(Keep.left).run()

      val tcp = bindTcp(env("TCP_HOST",bindHost),tcpPort,forBot=false)
      val botTcp = bindTcp("127.0.0.1",0,forBot=true)
      val tcpAddress = Await.result(tcp, 10.seconds).localAddress
      val botPort = Await.result(botTcp, 10.seconds).localAddress.getPort
      val bot = engine.command("bot.pl",botPort.toString,secret)
        .redirectOutput(ProcessBuilder.Redirect.INHERIT).start()
      system.registerOnTermination { if (bot.isAlive) bot.destroy() }
      sys.addShutdownHook { Await.ready(system.terminate(), 8.seconds); () }
      Await.result(botReady.future, 8.seconds)

      val ws = Flow[Message].mapAsync(1) {
        case text: TextMessage => text.textStream.limitWeighted(MaxMessage)(_.length.toLong).runFold("")(_ + _)
        case binary: BinaryMessage =>
          binary.dataStream.runWith(Sink.cancelled)
          Future.failed(new IllegalArgumentException("Expected a text message"))
      }.via(channel(lobby,false)).map(TextMessage.Strict(_))

      val route = concat(
        path("ws") { get { handleWebSocketMessages(ws) } },
        pathEndOrSingleSlash { get { getFromResource("web/index.html") } },
        path("app.js") { get { getFromResource("web/app.js") } },
        path("styles.css") { get { getFromResource("web/styles.css") } }
      )
      val http = Await.result(Http().newServerAt(bindHost,httpPort).bind(route), 10.seconds)
      println(s"RUBEZH | http://localhost:${http.localAddress.getPort} | TCP ${tcpAddress.getPort}")
    } catch {
      case scala.util.control.NonFatal(cause) =>
        System.err.println(s"Startup failed: ${cause.getMessage}")
        Await.ready(system.terminate(), 8.seconds)
        sys.exit(1)
    }
  }
}
