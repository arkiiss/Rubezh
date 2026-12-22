ThisBuild / scalaVersion := "2.13.16"
ThisBuild / version := "1.0.0"

lazy val bundle = taskKey[Unit]("Copy the built server and its runtime classpath")

lazy val root = (project in file(".")).settings(
  name := "rubezh",
  unmanagedBase := baseDirectory.value / "unmanaged-lib",
  libraryDependencies ++= Seq(
    "com.typesafe.akka" %% "akka-actor" % "2.6.20",
    "com.typesafe.akka" %% "akka-stream" % "2.6.20",
    "com.typesafe.akka" %% "akka-http" % "10.2.10",
    "io.spray" %% "spray-json" % "1.3.6"
  ),
  Compile / mainClass := Some("rubezh.Server"),
  bundle := {
    val server = (Compile / packageBin).value
    val dependencies = (Runtime / dependencyClasspath).value.map(_.data).filter(_.isFile)
    val directory = baseDirectory.value / "lib"
    IO.createDirectory(directory)
    IO.copyFile(server, directory / "rubezh.jar")
    dependencies.foreach(jar => IO.copyFile(jar, directory / jar.getName))
  }
)